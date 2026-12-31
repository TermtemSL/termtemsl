package routes

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"os"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"project-backend/middleware"
	"project-backend/model"
	"project-backend/services"
)

type VideoProcessor interface {
	ProcessVideo(context.Context, string, io.Reader) (*model.VideoUploadResponse, error)
}

type ProcessingHandler struct {
	processor VideoProcessor
	history   HistoryStore
	// Only the small set of active requests is kept in memory.
	mu     sync.Mutex
	active map[uuid.UUID]bool
	events *slog.Logger
}

func RegisterProcessingRoutes(group *gin.RouterGroup, processor VideoProcessor, history HistoryStore) {
	handler := &ProcessingHandler{
		processor: processor,
		history:   history,
		active:    make(map[uuid.UUID]bool),
		events:    slog.New(slog.NewJSONHandler(os.Stdout, nil)),
	}
	group.POST("/videos/process", handler.ProcessVideo)
}

// Lock only while changing the map. Two different users can process clips
// concurrently, but a slow model never builds an unbounded queue of videos.
func (h *ProcessingHandler) begin(id uuid.UUID) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.active[id] || len(h.active) >= 2 {
		return false
	}
	h.active[id] = true
	return true
}

func (h *ProcessingHandler) finish(id uuid.UUID) {
	h.mu.Lock()
	defer h.mu.Unlock()
	delete(h.active, id)
}

// ProcessVideo godoc
// @Summary Process a sign-language video
// @Description Sends a video to Python for MediaPipe extraction and existing model inference. Mock mode is identified explicitly. Does not change the trained model.
// @Tags Videos
// @Accept multipart/form-data
// @Produce json
// @Security BearerAuth
// @Param video formData file true "Short sign-language video (mp4, mov, avi, mkv, webm), maximum 32 MiB"
// @Param source formData string false "Clip source" Enums(upload,camera,live) default(upload)
// @Param save_history formData boolean false "Save only a real, non-live prediction to my history" default(false)
// @Success 200 {object} model.VideoUploadResponse
// @Failure 400 {object} map[string]string
// @Failure 401 {object} map[string]string
// @Failure 413 {object} map[string]string
// @Failure 422 {object} map[string]string
// @Failure 429 {object} map[string]string
// @Failure 502 {object} map[string]string
// @Failure 504 {object} map[string]string
// @Router /api/videos/process [post]
func (h *ProcessingHandler) ProcessVideo(c *gin.Context) {
	userID, ok := middleware.UserIDFromContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "unauthorized"})
		return
	}
	if !h.begin(userID) {
		c.Header("Retry-After", "2")
		c.JSON(429, gin.H{"error": "processing busy"})
		return
	}
	// defer runs when this function returns, including early error returns.
	defer h.finish(userID)
	defer removeUpload(c)
	file := readUpload(c)
	if file == nil {
		return
	}
	fields := c.Request.MultipartForm.Value
	kind := c.DefaultPostForm("source", "upload")
	save := c.DefaultPostForm("save_history", "false")
	if len(fields["source"]) > 1 || len(fields["save_history"]) > 1 ||
		(kind != "upload" && kind != "camera" && kind != "live") || (save != "true" && save != "false") {
		c.JSON(400, gin.H{"error": "invalid source or save_history"})
		return
	}
	source, err := file.Open()
	if err != nil {
		c.JSON(400, gin.H{"error": "could not read uploaded video"})
		return
	}
	defer source.Close()
	// The event log deliberately excludes tokens, user IDs, filenames and signs.
	started := time.Now()
	frames := 0
	mode := "none"
	defer func() {
		h.events.Info("ai_processing", "source", kind, "status", c.Writer.Status(),
			"elapsed_ms", time.Since(started).Milliseconds(), "frames", frames, "mode", mode)
	}()
	result, err := h.processor.ProcessVideo(c.Request.Context(), file.Filename, source)
	if err != nil {
		status, message := http.StatusBadGateway, "AI service unavailable or returned an invalid result"
		if errors.Is(err, services.ErrAIBusy) {
			c.Header("Retry-After", "2")
			status, message = 429, "processing busy"
		}
		if errors.Is(err, services.ErrAITimeout) {
			status, message = 504, "AI processing timed out; try a shorter clip"
		}
		if errors.Is(err, services.ErrVideoProcessing) {
			status, message = 422, "video could not be processed; use a readable clip with visible hands and upper body"
		}
		c.JSON(status, gin.H{"error": message})
		return
	}
	if result == nil || result.Data == nil {
		c.JSON(http.StatusBadGateway, gin.H{"error": "AI service returned an invalid result"})
		return
	}
	data := result.Data
	frames, mode = data.FrameCount, data.Prediction.Mode
	result.HistoryStatus = "skipped"
	// An optional database write must never throw away a successful prediction.
	if save == "true" && kind != "live" && mode == "model" {
		entry := model.HistoryEntry{
			ID:         uuid.New(),
			Source:     kind,
			Label:      data.Prediction.Label,
			Confidence: data.Prediction.Confidence,
			Mode:       mode,
			FrameCount: frames,
		}
		ctx, cancel := context.WithTimeout(c.Request.Context(), 3*time.Second)
		defer cancel()
		result.HistoryStatus = "unavailable"
		if h.history != nil && h.history.Save(ctx, userID, entry) == nil {
			result.HistoryStatus = "saved"
		}
	}
	c.JSON(http.StatusOK, result)
}
