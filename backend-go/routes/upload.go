package routes

import (
	"errors"
	"mime/multipart"
	"net/http"

	"github.com/gin-gonic/gin"
	"project-backend/utils"
)

const maxVideo = 32 << 20

// readUpload applies the same limits to the protected and legacy endpoints.
// The handler must call removeUpload when it finishes using the file.
func readUpload(c *gin.Context) *multipart.FileHeader {
	// Leave a little space for the multipart boundary and field names.
	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, maxVideo+(1<<20))
	if err := c.Request.ParseMultipartForm(4 << 20); err != nil {
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			c.JSON(413, gin.H{"error": "video exceeds upload limit"})
		} else {
			c.JSON(400, gin.H{"error": "invalid multipart video upload"})
		}
		return nil
	}
	files := c.Request.MultipartForm.File
	if len(files) != 1 || len(files["video"]) != 1 {
		c.JSON(400, gin.H{"error": "provide exactly one video in field 'video'"})
		return nil
	}
	file := files["video"][0]
	if file.Size > maxVideo {
		c.JSON(413, gin.H{"error": "video exceeds 32 MiB"})
		return nil
	}
	if file.Size == 0 || !utils.IsValidVideo(file.Filename) {
		c.JSON(400, gin.H{"error": "provide a nonempty mp4, mov, avi, mkv or webm video"})
		return nil
	}
	stream, err := file.Open()
	if err != nil {
		c.JSON(400, gin.H{"error": "could not read uploaded video"})
		return nil
	}
	defer stream.Close()
	if !utils.HasVideoHeader(file.Filename, stream) {
		c.JSON(400, gin.H{"error": "invalid video header"})
		return nil
	}
	return file
}

func removeUpload(c *gin.Context) {
	if form := c.Request.MultipartForm; form != nil {
		form.RemoveAll()
	}
}
