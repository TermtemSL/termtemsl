package routes

import (
	"context"
	"strconv"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"project-backend/middleware"
	"project-backend/model"
)

// A Go interface describes the methods the handlers use. Tests can supply
// an in-memory store and production passes a PostgreSQL implementation.
type HistoryStore interface {
	Save(context.Context, uuid.UUID, model.HistoryEntry) error
	List(context.Context, uuid.UUID, int) ([]model.HistoryEntry, error)
	Delete(context.Context, uuid.UUID, uuid.UUID) (bool, error)
}

type historyHandler struct{ store HistoryStore }

func RegisterHistoryRoutes(group *gin.RouterGroup, store HistoryStore) {
	h := historyHandler{store}
	group.GET("/history", h.list)
	group.DELETE("/history/:id", h.remove)
}

// The owner always comes from the verified Supabase token, never a URL or body.
func owner(c *gin.Context) (uuid.UUID, bool) {
	id, ok := middleware.UserIDFromContext(c)
	if !ok {
		c.AbortWithStatusJSON(401, gin.H{"error": "unauthorized"})
	}
	return id, ok
}

func dbContext(c *gin.Context) (context.Context, context.CancelFunc) {
	return context.WithTimeout(c.Request.Context(), 3*time.Second)
}

func unavailable(c *gin.Context) {
	c.JSON(503, gin.H{"error": "data service unavailable"})
}

// Limit skipped rows to keep paging costs bounded for both lists.
func pageOffset(c *gin.Context) (int, bool) {
	offset, err := strconv.Atoi(c.DefaultQuery("offset", "0"))
	if err != nil || offset < 0 || offset > 100000 {
		c.JSON(400, gin.H{"error": "invalid offset"})
		return 0, false
	}
	return offset, true
}

// list godoc
// @Summary Get my saved predictions, newest first, up to 50 per page
// @Tags History
// @Produce json
// @Security BearerAuth
// @Param offset query int false "Rows to skip" minimum(0) maximum(100000)
// @Success 200 {object} object{data=[]model.HistoryEntry}
// @Failure 400 {object} map[string]string
// @Failure 401 {object} map[string]string
// @Failure 503 {object} map[string]string
// @Router /api/history [get]
func (h historyHandler) list(c *gin.Context) {
	id, ok := owner(c)
	if !ok {
		return
	}
	offset, ok := pageOffset(c)
	if !ok {
		return
	}
	ctx, cancel := dbContext(c)
	defer cancel()
	items, err := h.store.List(ctx, id, offset)
	if err != nil {
		unavailable(c)
		return
	}
	if items == nil {
		items = []model.HistoryEntry{}
	}
	c.JSON(200, gin.H{"data": items})
}

// remove godoc
// @Summary Delete one of my saved predictions
// @Tags History
// @Produce json
// @Security BearerAuth
// @Param id path string true "History entry UUID"
// @Success 204
// @Failure 400 {object} map[string]string
// @Failure 401 {object} map[string]string
// @Failure 404 {object} map[string]string
// @Failure 503 {object} map[string]string
// @Router /api/history/{id} [delete]
func (h historyHandler) remove(c *gin.Context) {
	userID, ok := owner(c)
	if !ok {
		return
	}
	id, err := uuid.Parse(c.Param("id"))
	if err != nil || id.String() != c.Param("id") {
		c.JSON(400, gin.H{"error": "invalid entry id"})
		return
	}
	ctx, cancel := dbContext(c)
	defer cancel()
	deleted, err := h.store.Delete(ctx, userID, id)
	if err != nil {
		unavailable(c)
		return
	}
	// Return the same response for a missing entry and another person's entry.
	if !deleted {
		c.JSON(404, gin.H{"error": "entry not found"})
		return
	}
	c.Status(204)
}
