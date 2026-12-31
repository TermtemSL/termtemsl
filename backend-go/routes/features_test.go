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
	admin                    uuid.UUID
	owner                    uuid.UUID
	saved                    []model.HistoryEntry
	fail                     bool
	catalogCalls, usersCalls int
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

func (s *fakeStore) IsAdmin(_ context.Context, id uuid.UUID) (bool, error) {
	if s.fail {
		return false, errors.New("private SQL")
	}
	return s.admin == id, nil
}
func (s *fakeStore) Users(_ context.Context, id uuid.UUID, offset int) ([]model.AdminUser, error) {
	s.usersCalls++
	return []model.AdminUser{{ID: id}}, nil
}
func (s *fakeStore) Catalog(context.Context) ([]model.Lesson, error) {
	s.catalogCalls++
	return []model.Lesson{{ID: "family", Title: "Family Members", TotalSteps: 4}}, nil
}
func (s *fakeStore) Progress(_ context.Context, id uuid.UUID) (map[string]int, error) {
	steps := 0
	if id == s.owner {
		steps = 2
	}
	return map[string]int{"family": steps}, nil
}
func (s *fakeStore) Advance(_ context.Context, id uuid.UUID, lesson string, current int) (int, error) {
	if id != s.owner || lesson != "family" || current != 2 {
		return 0, errors.New("wrong fields")
	}
	return 3, nil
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
	RegisterAuthRoutes(g, s)
	RegisterHistoryRoutes(g, s)
	RegisterProcessingRoutes(g, fakeAI{mode}, s)
	RegisterLearningRoutes(g, s)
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

func TestAdminAndLessonIsolation(t *testing.T) {
	a, b := uuid.New(), uuid.New()
	s := &fakeStore{owner: a, admin: b}
	r := featureRouter(s, "model")
	if !strings.Contains(check(t, r, a, "GET", "/lessons", "", 200), `"steps_done":2`) ||
		!strings.Contains(check(t, r, b, "GET", "/lessons", "", 200), `"steps_done":0`) || s.catalogCalls != 1 {
		t.Fatal("cache must only share the catalog")
	}
	for _, bad := range []string{`{}`, `{"expected_steps":-1}`, `{"expected_steps":2,"user_id":"other"}`, `{"expected_steps":2}{}`, strings.Repeat("a", 2048)} {
		check(t, r, a, "POST", "/lessons/family/progress", bad, 400)
	}
	check(t, r, a, "POST", "/lessons/family/progress", `{"expected_steps":2}`, 200)
	check(t, r, a, "GET", "/admin/users?is_admin=true", "", 403)
	if s.usersCalls != 0 {
		t.Fatal("regular user reached directory")
	}
	if !strings.Contains(check(t, r, b, "GET", "/me", "", 200), `"is_admin":true`) {
		t.Fatal("missing admin link")
	}
	check(t, r, b, "GET", "/admin/users?offset=-1", "", 400)
	check(t, r, b, "GET", "/admin/users", "", 200)
	s.fail = true
	check(t, r, b, "GET", "/admin/users", "", 503)
	if s.usersCalls != 1 || strings.Contains(check(t, r, b, "GET", "/me", "", 200), `"is_admin":true`) {
		t.Fatal("admin permission must fail closed")
	}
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
