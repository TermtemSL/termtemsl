package model

import (
	"time"

	"github.com/google/uuid"
)

// HistoryEntry is one completed prediction. The owner comes from the verified
// session, so neither an email nor a user ID belongs in the public payload.
type HistoryEntry struct {
	ID         uuid.UUID `json:"id" swaggertype:"string" format:"uuid"`
	Source     string    `json:"source"`
	Label      string    `json:"label"`
	Confidence float64   `json:"confidence"`
	Mode       string    `json:"mode"`
	FrameCount int       `json:"frame_count"`
	CreatedAt  time.Time `json:"created_at"`
}
