package routes

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"regexp"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"project-backend/database"
	"project-backend/model"
)

type LearningStore interface {
	AdminAccess
	Catalog(context.Context) ([]model.Lesson, error)
	Progress(context.Context, uuid.UUID) (map[string]int, error)
	Advance(context.Context, uuid.UUID, string, int) (int, error)
	Users(context.Context, uuid.UUID, int) ([]model.AdminUser, error)
}

type learningHandler struct {
	store   LearningStore
	mu      sync.Mutex
	catalog []model.Lesson
	expires time.Time
}

func RegisterLearningRoutes(group *gin.RouterGroup, store LearningStore) {
	h := &learningHandler{store: store}
	group.GET("/lessons", h.lessons)
	group.POST("/lessons/:id/progress", h.advance)
	group.GET("/admin/users", h.users)
}

// Every learner sees the same titles. Store them for one minute in this Go
// process. Never put a user's progress, token or permissions into this cache.
func (h *learningHandler) titles(ctx context.Context) ([]model.Lesson, error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if time.Now().Before(h.expires) {
		return h.catalog, nil
	}
	list, err := h.store.Catalog(ctx)
	if err != nil {
		return nil, err
	}
	h.catalog = list
	h.expires = time.Now().Add(time.Minute)
	return list, nil
}

type lessonView struct {
	model.Lesson
	StepsDone int `json:"steps_done"`
}

// lessons godoc
// @Summary List lessons with my practice progress
// @Tags Education
// @Produce json
// @Security BearerAuth
// @Success 200 {object} object{data=[]lessonView}
// @Failure 401 {object} map[string]string
// @Failure 503 {object} map[string]string
// @Router /api/lessons [get]
func (h *learningHandler) lessons(c *gin.Context) {
	userID, ok := owner(c)
	if !ok {
		return
	}
	ctx, cancel := dbContext(c)
	defer cancel()
	list, err := h.titles(ctx)
	if err != nil {
		unavailable(c)
		return
	}
	progress, err := h.store.Progress(ctx, userID)
	if err != nil {
		unavailable(c)
		return
	}
	items := make([]lessonView, 0, len(list))
	for _, lesson := range list {
		items = append(items, lessonView{Lesson: lesson, StepsDone: progress[lesson.ID]})
	}
	c.JSON(200, gin.H{"data": items})
}

type progressRequest struct {
	ExpectedSteps *int `json:"expected_steps" binding:"required" minimum:"0"`
}

var lessonID = regexp.MustCompile("^[a-z0-9_-]{1,64}$")

// advance godoc
// @Summary Mark one practice step done, ignoring duplicate submissions
// @Tags Education
// @Security BearerAuth
// @Accept json
// @Produce json
// @Param id path string true "Lesson identifier"
// @Param request body progressRequest true "Current number of completed steps"
// @Success 200 {object} object{steps_done=int}
// @Failure 400 {object} map[string]string
// @Failure 401 {object} map[string]string
// @Failure 404 {object} map[string]string
// @Failure 503 {object} map[string]string
// @Router /api/lessons/{id}/progress [post]
func (h *learningHandler) advance(c *gin.Context) {
	userID, ok := owner(c)
	if !ok {
		return
	}
	id := c.Param("id")
	var body progressRequest
	// Decode only the small, expected JSON object. The client cannot set a
	// score, impersonate a user, or jump straight to the final practice step.
	decoder := json.NewDecoder(http.MaxBytesReader(c.Writer, c.Request.Body, 1024))
	decoder.DisallowUnknownFields()
	if !lessonID.MatchString(id) || c.ContentType() != "application/json" || decoder.Decode(&body) != nil ||
		decoder.Decode(new(any)) != io.EOF || body.ExpectedSteps == nil || *body.ExpectedSteps < 0 || *body.ExpectedSteps > 100000 {
		c.JSON(400, gin.H{"error": "invalid lesson or expected_steps"})
		return
	}
	ctx, cancel := dbContext(c)
	defer cancel()
	steps, err := h.store.Advance(ctx, userID, id, *body.ExpectedSteps)
	if errors.Is(err, database.ErrLessonNotFound) {
		c.JSON(404, gin.H{"error": "lesson not found"})
		return
	}
	if err != nil {
		unavailable(c)
		return
	}
	c.JSON(200, gin.H{"steps_done": steps})
}

// users godoc
// @Summary List up to 50 user IDs and creation dates (admins only)
// @Tags Admin
// @Produce json
// @Security BearerAuth
// @Param offset query int false "Rows to skip" minimum(0) maximum(100000)
// @Success 200 {object} object{data=[]model.AdminUser}
// @Failure 400 {object} map[string]string
// @Failure 401 {object} map[string]string
// @Failure 403 {object} map[string]string
// @Failure 503 {object} map[string]string
// @Router /api/admin/users [get]
func (h *learningHandler) users(c *gin.Context) {
	id, ok := owner(c)
	if !ok {
		return
	}
	ctx, cancel := dbContext(c)
	defer cancel()
	allowed, err := h.store.IsAdmin(ctx, id)
	if err != nil {
		unavailable(c)
		return
	}
	if !allowed {
		c.JSON(403, gin.H{"error": "forbidden"})
		return
	}
	offset, ok := pageOffset(c)
	if !ok {
		return
	}
	rows, err := h.store.Users(ctx, id, offset)
	if err != nil {
		unavailable(c)
		return
	}
	if rows == nil {
		rows = []model.AdminUser{}
	}
	c.JSON(200, gin.H{"data": rows})
}
