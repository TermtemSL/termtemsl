package model

import (
	"time"

	"github.com/google/uuid"
)

// Lesson describes shared content. A user's progress is stored separately.
type Lesson struct {
	ID         string `json:"id"`
	Title      string `json:"title"`
	Category   string `json:"category"`
	TotalSteps int    `json:"total_steps"`
}

// AdminUser deliberately excludes credentials, contact details and activity.
type AdminUser struct {
	ID        uuid.UUID `json:"id" swaggertype:"string" format:"uuid"`
	CreatedAt time.Time `json:"created_at"`
}
