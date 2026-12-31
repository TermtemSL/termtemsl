package routes

import (
	"bytes"
	"mime/multipart"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"github.com/gin-gonic/gin"
	"project-backend/utils"
)

func TestLegacyUploadBoundaries(t *testing.T) {
	// Use an empty temporary folder. These tests never touch saved local uploads.
	t.Chdir(t.TempDir())
	gin.SetMode(gin.TestMode)
	router := gin.New()
	RegisterVideoRoutes(router)
	upload := func(clip []byte, want int) {
		t.Helper()
		var body bytes.Buffer
		writer := multipart.NewWriter(&body)
		file, _ := writer.CreateFormFile("video", "original.mp4")
		file.Write(clip)
		writer.Close()
		req := httptest.NewRequest("POST", "/api/videos/upload", &body)
		req.Header.Set("Content-Type", writer.FormDataContentType())
		res := httptest.NewRecorder()
		router.ServeHTTP(res, req)
		if res.Code != want {
			t.Fatalf("got %d: %s", res.Code, res.Body)
		}
	}
	upload([]byte("renamed text file"), 400)
	clip := []byte("\x00\x00\x00\x18ftypisom")
	upload(clip, 200)
	files, err := os.ReadDir(utils.UploadDir)
	if err != nil || len(files) != 1 || files[0].Name() == "original.mp4" {
		t.Fatal("expected one generated filename")
	}
	// Simulate a full quota with a sparse file rather than writing 256 MiB.
	if err := os.Truncate(filepath.Join(utils.UploadDir, files[0].Name()), 256<<20); err != nil {
		t.Fatal(err)
	}
	upload(clip, 500)
}
