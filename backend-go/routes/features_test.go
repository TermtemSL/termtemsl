package routes

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"project-backend/auth"
	"project-backend/middleware"
	"project-backend/model"
)

// The fake uses two identities so a cached or unfiltered response is visible.
type fakeStore struct {
	owner uuid.UUID
	saved []model.HistoryEntry
	fail  bool
}

func (s *fakeStore) Save(_ context.Context, id uuid.UUID, item model.HistoryEntry) error {
	if s.fail {
		return errors.New("private SQL")
	}
	s.owner = id
	s.saved = append(s.saved, item)
	return nil
}
func (s *fakeStore) List(_ context.Context, id uuid.UUID, offset int) ([]model.HistoryEntry, error) {
	if s.fail {
		return nil, errors.New("private SQL")
	}
	if s.owner != id || offset >= len(s.saved) {
		return nil, nil
	}
	return s.saved[offset:], nil
}
func (s *fakeStore) Delete(_ context.Context, id, key uuid.UUID) (bool, error) {
	if s.owner != id {
		return false, nil
	}
	for i, entry := range s.saved {
		if entry.ID == key {
			s.saved = append(s.saved[:i], s.saved[i+1:]...)
			return true, nil
		}
	}
	return false, nil
}

type fakeAI struct{ mode string }

func (a fakeAI) ProcessVideo(context.Context, string, io.Reader) (*model.VideoUploadResponse, error) {
	return &model.VideoUploadResponse{Success: true, Data: &model.VideoUploadData{
		FrameCount: 12, LandmarksDetected: true, Prediction: model.PredictionData{Mode: a.mode, Label: "สวัสดี", Confidence: .91},
	}}, nil
}

func featureRouter(s *fakeStore, mode string) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	g := r.Group("/api")
	// Use deterministic test IDs. Production resolves them from the verified JWT.
	g.Use(func(c *gin.Context) {
		id, err := uuid.Parse(c.GetHeader("X-Test-ID"))
		if err != nil {
			c.AbortWithStatus(401)
			return
		}
		middleware.SetIdentity(c, auth.Identity{UserID: id})
		c.Next()
	})
	RegisterHistoryRoutes(g, s)
	RegisterProcessingRoutes(g, fakeAI{mode}, s)
	return r
}

func check(t *testing.T, r *gin.Engine, user uuid.UUID, method, path, body string, status int) string {
	t.Helper()
	req := httptest.NewRequest(method, "/api"+path, strings.NewReader(body))
	req.Header.Set("X-Test-ID", user.String())
	req.Header.Set("Content-Type", "application/json")
	res := httptest.NewRecorder()
	r.ServeHTTP(res, req)
	if res.Code != status || strings.Contains(res.Body.String(), "private SQL") {
		t.Fatalf("%s %s: %d %s", method, path, res.Code, res.Body)
	}
	return res.Body.String()
}

func sendClip(t *testing.T, r *gin.Engine, id uuid.UUID, source, save, raw string, status int) string {
	t.Helper()
	var body bytes.Buffer
	w := multipart.NewWriter(&body)
	if source != "" {
		w.WriteField("source", source)
	}
	if save != "" {
		w.WriteField("save_history", save)
	}
	file, _ := w.CreateFormFile("video", "camera.webm")
	file.Write([]byte(raw))
	w.Close()
	req := httptest.NewRequest(http.MethodPost, "/api/videos/process", &body)
	req.Header.Set("Content-Type", w.FormDataContentType())
	req.Header.Set("X-Test-ID", id.String())
	res := httptest.NewRecorder()
	r.ServeHTTP(res, req)
	if res.Code != status {
		t.Fatalf("got %d: %s", res.Code, res.Body)
	}
	var result model.VideoUploadResponse
	if status == 200 && (json.Unmarshal(res.Body.Bytes(), &result) != nil || !result.Success || result.Data.Prediction.Label != "สวัสดี") {
		t.Fatal("lost translation")
	}
	return result.HistoryStatus
}

func TestHistoryRequiresConsentAndOwner(t *testing.T) {
	s := &fakeStore{}
	r := featureRouter(s, "model")
	user, other := uuid.New(), uuid.New()
	clip := "\x1a\x45\xdf\xa3webm-example"
	sendClip(t, r, user, "camera", "true", "fake renamed content", 400)
	sendClip(t, r, user, "bad", "true", clip, 400)
	sendClip(t, r, user, "upload", "yes", clip, 400)
	if sendClip(t, r, user, "", "", clip, 200) != "skipped" || sendClip(t, r, user, "live", "true", clip, 200) != "skipped" ||
		sendClip(t, featureRouter(s, "mock"), user, "upload", "true", clip, 200) != "skipped" || len(s.saved) != 0 {
		t.Fatal("unexpected persistence")
	}
	if sendClip(t, r, user, "camera", "true", clip, 200) != "saved" || len(s.saved) != 1 || s.saved[0].Source != "camera" {
		t.Fatal("camera result missing")
	}
	id := s.saved[0].ID.String()
	check(t, r, user, "GET", "/history?offset=-1", "", 400)
	if strings.Contains(check(t, r, user, "GET", "/history?offset=50", "", 200), id) {
		t.Fatal("page offset ignored")
	}
	if !strings.Contains(check(t, r, user, "GET", "/history", "", 200), id) {
		t.Fatal("missing own result")
	}
	if strings.Contains(check(t, r, other, "GET", "/history?user_id="+user.String(), "", 200), id) {
		t.Fatal("leaked another owner's result")
	}
	check(t, r, other, "DELETE", "/history/"+id, "", 404)
	check(t, r, user, "DELETE", "/history/bad", "", 400)
	check(t, r, user, "DELETE", "/history/"+id, "", 204)
	check(t, r, user, "DELETE", "/history/"+id, "", 404)
	s.fail = true
	if sendClip(t, r, user, "camera", "true", clip, 200) != "unavailable" {
		t.Fatal("missing persistence warning")
	}
	check(t, r, user, "GET", "/history", "", 503)
}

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
