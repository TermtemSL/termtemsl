package utils

import (
	"io"
	"path/filepath"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/google/uuid"
)

const UploadDir = "uploads"
const OutputDir = "outputs"

func GenerateVideoID() string {
	return uuid.New().String()
}

func IsValidVideo(filename string) bool {
	// Filenames go into a multipart header on the second request to Python.
	if len(filename) > 255 || !utf8.ValidString(filename) || strings.ContainsAny(filename, "/\\\"") || strings.IndexFunc(filename, unicode.IsControl) >= 0 {
		return false
	}
	ext := strings.ToLower(filepath.Ext(filename))

	validExtensions := map[string]bool{
		".mp4":  true,
		".mov":  true,
		".avi":  true,
		".mkv":  true,
		".webm": true,
	}

	return validExtensions[ext]
}

// HasVideoHeader rejects obvious renames cheaply. Python still has to decode
// the video because a file signature alone cannot prove a clip is readable.
func HasVideoHeader(filename string, file io.Reader) bool {
	var head [12]byte
	if _, err := io.ReadFull(file, head[:]); err != nil {
		return false
	}
	switch strings.ToLower(filepath.Ext(filename)) {
	case ".mp4", ".mov":
		return string(head[4:8]) == "ftyp" || (strings.EqualFold(filepath.Ext(filename), ".mov") && string(head[4:8]) == "moov")
	case ".webm", ".mkv":
		return string(head[:4]) == "\x1a\x45\xdf\xa3"
	case ".avi":
		return string(head[:4]) == "RIFF" && string(head[8:]) == "AVI "
	}
	return false
}
