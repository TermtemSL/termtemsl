package database

import (
	"context"
	"database/sql"
	"errors"

	"github.com/google/uuid"
	"project-backend/model"
)

// Mock results are only for the UI. Since this is always true for saved
// results there is no need for a repeated mode column in the database.
var ErrMockHistory = errors.New("only real model results can be saved")

// History shares the connection pool opened by main.go across requests.
type History struct{ DB *sql.DB }

// withUser keeps the caller ID and all related queries on one connection.
// The final true makes set_config local to this transaction. PostgreSQL clears
// it on commit or rollback before another request borrows the connection.
func withUser(ctx context.Context, db *sql.DB, userID uuid.UUID, run func(*sql.Tx) error) error {
	if userID == uuid.Nil {
		return errors.New("verified user ID is required")
	}
	return withAppRole(ctx, db, func(tx *sql.Tx) error {
		if _, err := tx.ExecContext(ctx, "SELECT set_config('termtem.user_id', $1, true)", userID.String()); err != nil {
			return err
		}
		return run(tx)
	})
}

// Even a privileged connection must drop to the restricted application role.
// SET LOCAL restores its old role when the transaction finishes.
func withAppRole(ctx context.Context, db *sql.DB, run func(*sql.Tx) error) error {
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	// Rollback also covers early returns. After a commit it is a harmless no-op.
	defer tx.Rollback()
	if _, err := tx.ExecContext(ctx, "SET LOCAL ROLE termtem_app"); err != nil {
		return err
	}
	if err := run(tx); err != nil {
		return err
	}
	return tx.Commit()
}

func (h History) Save(ctx context.Context, userID uuid.UUID, entry model.HistoryEntry) error {
	if entry.Mode != "model" {
		return ErrMockHistory
	}
	if entry.ID == uuid.Nil {
		entry.ID = uuid.New()
	}
	return withUser(ctx, h.DB, userID, func(tx *sql.Tx) error {
		// Bind each value to a placeholder. The label is data, never SQL.
		// PostgreSQL timestamps the saved prediction on the server.
		_, err := tx.ExecContext(ctx, `
			INSERT INTO termtem.translation_history
				(id, user_id, source, label, confidence, frame_count)
			VALUES ($1, $2, $3, $4, $5, $6)`,
			entry.ID, userID, entry.Source, entry.Label, entry.Confidence, entry.FrameCount)
		return err
	})
}

func (h History) List(ctx context.Context, userID uuid.UUID, offset int) ([]model.HistoryEntry, error) {
	result := make([]model.HistoryEntry, 0)
	err := withUser(ctx, h.DB, userID, func(tx *sql.Tx) error {
		// Keep the owner filter even for a database account that bypasses RLS.
		rows, err := tx.QueryContext(ctx, `
			SELECT id, source, label, confidence, frame_count, created_at
			FROM termtem.translation_history
			WHERE user_id = $1 ORDER BY created_at DESC, id DESC LIMIT 50 OFFSET $2`, userID, offset)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			entry := model.HistoryEntry{Mode: "model"}
			if err := rows.Scan(&entry.ID, &entry.Source, &entry.Label, &entry.Confidence,
				&entry.FrameCount, &entry.CreatedAt); err != nil {
				return err
			}
			result = append(result, entry)
		}
		return rows.Err()
	})
	return result, err
}

func (h History) Delete(ctx context.Context, userID, id uuid.UUID) (bool, error) {
	var count int64
	err := withUser(ctx, h.DB, userID, func(tx *sql.Tx) error {
		result, err := tx.ExecContext(ctx,
			"DELETE FROM termtem.translation_history WHERE user_id = $1 AND id = $2", userID, id)
		if err != nil {
			return err
		}
		count, err = result.RowsAffected()
		return err
	})
	// A missing entry and an entry belonging to someone else look identical.
	return err == nil && count == 1, err
}
