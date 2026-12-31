package routes

import (
	"net/http"
	"sync"

	"github.com/gin-gonic/gin"

	"project-backend/services"
)

// RegisterVideoRoutes attaches video-related routes to the router.
func RegisterVideoRoutes(r *gin.Engine) {
	api := r.Group("/api/videos")
	{
		api.POST("/upload", UploadVideo)
	}
}

// Only one anonymous upload may parse or write at a time in this process.
var legacyUpload sync.Mutex

// UploadVideo godoc
// @Summary      Upload a video file
// @Description  Accepts a multipart/form-data video upload and saves it to disk
// @Tags         Videos
// @Accept       multipart/form-data
// @Produce      json
// @Param        video  formData  file  true  "Video file to upload (mp4, mov, avi, mkv, webm, max 32 MiB)"
// @Success      200    {object}  map[string]string  "video uploaded successfully"
// @Failure      400    {object}  map[string]string  "bad request - no file or invalid type"
// @Failure      413    {object}  map[string]string
// @Failure      429    {object}  map[string]string
// @Failure      500    {object}  map[string]string  "internal server error"
// @Router       /api/videos/upload [post]
func UploadVideo(c *gin.Context) {
	if !legacyUpload.TryLock() {
		c.JSON(429, gin.H{"error": "upload busy"})
		return
	}
	defer legacyUpload.Unlock()
	defer removeUpload(c)
	fileHeader := readUpload(c)
	if fileHeader == nil {
		return
	}

	savedName, err := services.SaveVideo(fileHeader)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"error": "upload storage unavailable",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"message":  "video uploaded successfully",
		"filename": savedName,
	})
}
