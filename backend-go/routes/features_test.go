package routes

import (
	"testing"

	"github.com/google/uuid"
)

func TestBoundActiveRequests(t *testing.T) {
	h := ProcessingHandler{active: map[uuid.UUID]bool{}}
	a, b, c := uuid.New(), uuid.New(), uuid.New()
	if !h.begin(a) || h.begin(a) || !h.begin(b) || h.begin(c) {
		t.Fatal("unexpected concurrency limit")
	}
	h.finish(a)
	if !h.begin(c) {
		t.Fatal("slot not released")
	}
}
