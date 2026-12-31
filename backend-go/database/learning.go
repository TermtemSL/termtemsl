package database

import (
	"context"
	"database/sql"
	"errors"

	"github.com/google/uuid"
	"project-backend/model"
)

var ErrLessonNotFound = errors.New("lesson not found")

type Learning struct{ DB *sql.DB }

// Catalog returns only the shared lesson descriptions. It is safe for Go to
// cache these across requests because they contain no learner information.
func (l Learning) Catalog(ctx context.Context) ([]model.Lesson, error) {
	result := make([]model.Lesson, 0)
	err := withAppRole(ctx, l.DB, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, `
			SELECT id, title, category, total_steps
			FROM termtem.lessons ORDER BY display_order`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var lesson model.Lesson
			if err := rows.Scan(&lesson.ID, &lesson.Title, &lesson.Category, &lesson.TotalSteps); err != nil {
				return err
			}
			result = append(result, lesson)
		}
		return rows.Err()
	})
	return result, err
}

func (l Learning) Progress(ctx context.Context, userID uuid.UUID) (map[string]int, error) {
	progress := make(map[string]int)
	err := withUser(ctx, l.DB, userID, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx,
			"SELECT lesson_id, steps_done FROM termtem.lesson_progress WHERE user_id = $1", userID)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var id string
			var count int
			if err := rows.Scan(&id, &count); err != nil {
				return err
			}
			progress[id] = count
		}
		return rows.Err()
	})
	return progress, err
}

func (l Learning) Advance(ctx context.Context, userID uuid.UUID, lessonID string, expectedSteps int) (int, error) {
	var count int
	err := withUser(ctx, l.DB, userID, func(tx *sql.Tx) error {
		// The first practice starts at zero. On a retry PostgreSQL locks the
		// existing row and checks its current value before incrementing again.
		// Two requests for the same step therefore count as a single step.
		err := tx.QueryRowContext(ctx, `
			INSERT INTO termtem.lesson_progress AS p (user_id, lesson_id, steps_done)
			SELECT $1, id, CASE WHEN $3::integer = 0 THEN 1 ELSE 0 END
			FROM termtem.lessons WHERE id = $2
			ON CONFLICT (user_id, lesson_id) DO UPDATE SET steps_done =
			    CASE WHEN p.steps_done = $3 AND p.steps_done <
			        (SELECT total_steps FROM termtem.lessons WHERE id = $2)
			    THEN p.steps_done + 1 ELSE p.steps_done END
			RETURNING steps_done`, userID, lessonID, expectedSteps).Scan(&count)
		if errors.Is(err, sql.ErrNoRows) {
			return ErrLessonNotFound
		}
		return err
	})
	return count, err
}

func (l Learning) IsAdmin(ctx context.Context, userID uuid.UUID) (bool, error) {
	var allowed bool
	err := withUser(ctx, l.DB, userID, func(tx *sql.Tx) error {
		return tx.QueryRowContext(ctx, "SELECT termtem.is_admin()").Scan(&allowed)
	})
	return err == nil && allowed, err
}

func (l Learning) Users(ctx context.Context, adminID uuid.UUID, offset int) ([]model.AdminUser, error) {
	users := make([]model.AdminUser, 0)
	err := withUser(ctx, l.DB, adminID, func(tx *sql.Tx) error {
		// The database function checks the allowlist again before reading users.
		// The app role has no direct access to Supabase's account table.
		rows, err := tx.QueryContext(ctx, "SELECT id, created_at FROM termtem.list_users($1)", offset)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var user model.AdminUser
			if err := rows.Scan(&user.ID, &user.CreatedAt); err != nil {
				return err
			}
			users = append(users, user)
		}
		return rows.Err()
	})
	return users, err
}
