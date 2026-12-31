package database

import (
	"context"
	"database/sql"
	"errors"
	"net/url"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"
	"project-backend/model"
)

// The test never reads DATABASE_URL. Its only target is a fresh database
// created on a separately configured, disposable local PostgreSQL server.
func isolatedDB(t *testing.T, ctx context.Context) *sql.DB {
	t.Helper()
	dsn := os.Getenv("TERMTEM_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("set TERMTEM_TEST_DATABASE_URL to run the local Postgres integration tests")
	}
	u, err := url.Parse(dsn)
	if err != nil || u.Scheme != "postgres" || u.Hostname() != "127.0.0.1" || u.Port() == "" ||
		u.Path != "/termtem_test" || u.RawQuery != "sslmode=disable" || u.Fragment != "" {
		t.Fatal("use a local postgres://...@127.0.0.1:PORT/termtem_test?sslmode=disable test URL")
	}
	admin, err := Open(dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { admin.Close() })
	// SQL identifiers cannot use $1. The name below contains only a fixed
	// prefix and randomly generated hexadecimal digits, never user input.
	name := "termtem_check_" + strings.ReplaceAll(uuid.NewString(), "-", "")
	execSQL(t, ctx, admin, "CREATE DATABASE "+name+" TEMPLATE template0")
	t.Cleanup(func() {
		cleanup, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		execSQL(t, cleanup, admin, "DROP DATABASE "+name)
	})
	u.Path = "/" + name
	db, err := Open(u.String())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	execSQL(t, ctx, db, `CREATE SCHEMA auth;
		CREATE TABLE auth.users (id uuid PRIMARY KEY, created_at timestamptz NOT NULL DEFAULT now())`)
	// A second run should preserve existing rows and privileges.
	for range 2 {
		for _, migration := range []string{"001_translation_history.sql", "002_learning.sql"} {
			body, err := os.ReadFile("migrations/" + migration)
			if err != nil {
				t.Fatal(err)
			}
			execSQL(t, ctx, db, string(body))
		}
	}
	return db
}

func execSQL(t *testing.T, ctx context.Context, db *sql.DB, query string, args ...any) {
	t.Helper()
	if _, err := db.ExecContext(ctx, query, args...); err != nil {
		t.Fatal(err)
	}
}

func requireSQLState(t *testing.T, err error, code string) {
	t.Helper()
	var pgErr *pgconn.PgError
	if !errors.As(err, &pgErr) || pgErr.Code != code {
		t.Fatalf("wanted SQLSTATE %s, got %v", code, err)
	}
}

func TestPostgres(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	db := isolatedDB(t, ctx)
	alice, bob := uuid.New(), uuid.New()
	execSQL(t, ctx, db, "INSERT INTO auth.users(id) VALUES ($1), ($2)", alice, bob)
	history, learning := History{DB: db}, Learning{DB: db}

	t.Run("history isolation and constraints", func(t *testing.T) {
		// Reuse one connection to catch any identity left over after a request.
		db.SetMaxOpenConns(1)
		defer db.SetMaxOpenConns(10)
		entry := model.HistoryEntry{ID: uuid.New(), Source: "camera", Label: "สวัสดี",
			Confidence: 0.78, Mode: "model", FrameCount: 64}
		if err := history.Save(ctx, alice, entry); err != nil {
			t.Fatal(err)
		}
		items, err := history.List(ctx, alice, 0)
		if err != nil || len(items) != 1 || items[0].ID != entry.ID || items[0].Label != entry.Label || items[0].CreatedAt.IsZero() {
			t.Fatalf("owner history = %v, %v", items, err)
		}
		if items, err := history.List(ctx, bob, 0); err != nil || len(items) != 0 {
			t.Fatalf("other user's history = %v, %v", items, err)
		}
		if removed, err := history.Delete(ctx, bob, entry.ID); err != nil || removed {
			t.Fatalf("other user's delete = %t, %v", removed, err)
		}
		// Bypass the Go owner filter to verify the database also enforces it.
		checkEmpty := func(tx *sql.Tx) error {
			var n int
			err := tx.QueryRowContext(ctx, "SELECT count(*) FROM termtem.translation_history").Scan(&n)
			if n != 0 {
				t.Errorf("unexpected rows visible through row-level security = %d", n)
			}
			return err
		}
		if err := withUser(ctx, db, bob, checkEmpty); err != nil {
			t.Fatal(err)
		}
		if err := withAppRole(ctx, db, checkEmpty); err != nil {
			t.Fatal(err)
		}
		err = withUser(ctx, db, bob, func(tx *sql.Tx) error {
			_, err := tx.ExecContext(ctx, `INSERT INTO termtem.translation_history
				(user_id, source, label, confidence, frame_count)
				VALUES ($1, 'upload', 'a', 1, 3)`, alice)
			return err
		})
		requireSQLState(t, err, "42501")
		if removed, err := history.Delete(ctx, alice, entry.ID); err != nil || !removed {
			t.Fatalf("owner delete = %t, %v", removed, err)
		}
		mock := entry
		mock.Mode = "mock"
		if err := history.Save(ctx, alice, mock); !errors.Is(err, ErrMockHistory) {
			t.Fatal("mock result accepted")
		}
		for _, invalidate := range []func(*model.HistoryEntry){
			func(e *model.HistoryEntry) { e.Source = "live" },
			func(e *model.HistoryEntry) { e.Confidence = 1.1 },
			func(e *model.HistoryEntry) { e.Label = " " },
			func(e *model.HistoryEntry) { e.FrameCount = 0 },
		} {
			bad := entry
			invalidate(&bad)
			requireSQLState(t, history.Save(ctx, alice, bad), "23514")
		}
		requireSQLState(t, history.Save(ctx, uuid.New(), entry), "23503")
	})

	t.Run("newest 50 and indexes", func(t *testing.T) {
		execSQL(t, ctx, db, `INSERT INTO termtem.translation_history
			(user_id, source, label, confidence, frame_count, created_at)
			SELECT $1, 'upload', 'result', 0.5, n, now() + n * interval '1 second'
			FROM generate_series(1,51) AS n`, alice)
		items, err := history.List(ctx, alice, 0)
		if err != nil || len(items) != 50 || items[0].FrameCount != 51 || items[49].FrameCount != 2 {
			t.Fatalf("expected the newest 50 entries, got %d, %v", len(items), err)
		}
		older, err := history.List(ctx, alice, 50)
		if err != nil || len(older) != 1 || older[0].FrameCount != 1 {
			t.Fatal("older predictions are inaccessible")
		}
		for _, name := range []string{"translation_history_owner_latest", "lesson_progress_lesson"} {
			var valid bool
			err := db.QueryRowContext(ctx, "SELECT indisvalid FROM pg_index WHERE indexrelid = to_regclass($1)", "termtem."+name).Scan(&valid)
			if err != nil || !valid {
				t.Fatalf("index %s invalid or missing, %v", name, err)
			}
		}
	})

	t.Run("lesson retries and privacy", func(t *testing.T) {
		catalog, err := learning.Catalog(ctx)
		if err != nil || len(catalog) != 5 || catalog[0].ID != "greetings" || catalog[0].TotalSteps != 5 {
			t.Fatalf("catalog = %v, %v", catalog, err)
		}
		if _, err := learning.Advance(ctx, alice, "missing", 0); !errors.Is(err, ErrLessonNotFound) {
			t.Fatalf("missing lesson = %v", err)
		}
		// Both clients saw zero completed steps. Only one should be counted.
		var requests sync.WaitGroup
		for range 2 {
			requests.Go(func() {
				if n, err := learning.Advance(ctx, alice, "greetings", 0); err != nil || n != 1 {
					t.Errorf("retry = %d, %v", n, err)
				}
			})
		}
		requests.Wait()
		for current := 1; current <= 5; current++ {
			if n, err := learning.Advance(ctx, alice, "greetings", current); err != nil || n != min(current+1, 5) {
				t.Fatalf("step %d = %d, %v", current, n, err)
			}
		}
		if p, err := learning.Progress(ctx, alice); err != nil || p["greetings"] != 5 {
			t.Fatalf("owner's progress = %v, %v", p, err)
		}
		if p, err := learning.Progress(ctx, bob); err != nil || len(p) != 0 {
			t.Fatalf("other user's progress = %v, %v", p, err)
		}
		err = withUser(ctx, db, alice, func(tx *sql.Tx) error {
			_, err := tx.ExecContext(ctx, "UPDATE termtem.lesson_progress SET steps_done = 6")
			return err
		})
		requireSQLState(t, err, "23514")
	})

	t.Run("read only admin pages", func(t *testing.T) {
		if ok, err := learning.IsAdmin(ctx, alice); err != nil || ok {
			t.Fatalf("initial admin = %t, %v", ok, err)
		}
		_, err := learning.Users(ctx, alice, 0)
		requireSQLState(t, err, "42501")
		execSQL(t, ctx, db, "INSERT INTO termtem.admins(user_id) VALUES ($1)", alice)
		execSQL(t, ctx, db, "INSERT INTO auth.users(id) SELECT gen_random_uuid() FROM generate_series(1,49)")
		if ok, err := learning.IsAdmin(ctx, alice); err != nil || !ok {
			t.Fatalf("allowlisted admin = %t, %v", ok, err)
		}
		if users, err := learning.Users(ctx, alice, 0); err != nil || len(users) != 50 || users[0].CreatedAt.IsZero() {
			t.Fatalf("first page size = %d, %v", len(users), err)
		}
		if users, err := learning.Users(ctx, alice, 50); err != nil || len(users) != 1 {
			t.Fatalf("second page size = %d, %v", len(users), err)
		}
		_, err = learning.Users(ctx, bob, 0)
		requireSQLState(t, err, "42501")
		_, err = learning.Users(ctx, alice, -1)
		requireSQLState(t, err, "22023")
		for _, query := range []string{"SELECT * FROM auth.users", "SELECT * FROM termtem.admins", "DELETE FROM termtem.admins"} {
			err := withUser(ctx, db, alice, func(tx *sql.Tx) error {
				_, err := tx.ExecContext(ctx, query)
				return err
			})
			requireSQLState(t, err, "42501")
		}
	})

	t.Run("account deletion cascades", func(t *testing.T) {
		execSQL(t, ctx, db, "DELETE FROM auth.users WHERE id = $1", alice)
		for _, table := range []string{"translation_history", "lesson_progress", "admins"} {
			var n int
			err := db.QueryRowContext(ctx, "SELECT count(*) FROM termtem."+table+" WHERE user_id = $1", alice).Scan(&n)
			if err != nil || n != 0 {
				t.Fatalf("%s has %d orphan rows, %v", table, n, err)
			}
		}
	})
}
