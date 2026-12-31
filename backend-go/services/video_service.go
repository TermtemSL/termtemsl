package services

import (
	"fmt"
	"io"
	"mime/multipart"
	"os"
	"path/filepath"

	"project-backend/utils"
)

// SaveVideo saves an uploaded video file to the uploads directory.
// It validates the file extension and returns the saved filename.
func SaveVideo(fileHeader *multipart.FileHeader) (string, error) {
	originalName := fileHeader.Filename

	// Validate file extension
	if !utils.IsValidVideo(originalName) {
		return "", fmt.Errorf("unsupported file type: only mp4, mov, avi, mkv, webm are allowed")
	}

	// Ensure uploads directory exists
	if err := os.MkdirAll(utils.UploadDir, 0700); err != nil {
		return "", fmt.Errorf("failed to create upload directory: %w", err)
	}

	// Bound disk consumption even when the legacy public route is used repeatedly.
	entries, err := os.ReadDir(utils.UploadDir)
	if err != nil {
		return "", err
	}
	total := fileHeader.Size
	for _, entry := range entries {
		info, err := entry.Info()
		if err != nil {
			return "", err
		}
		total += info.Size()
	}
	if total > 256<<20 || len(entries) >= 256 {
		return "", fmt.Errorf("upload quota exceeded")
	}

	// Generate a unique filename to avoid collisions
	videoID := utils.GenerateVideoID()
	ext := filepath.Ext(originalName)
	savedName := videoID + ext
	destPath := filepath.Join(utils.UploadDir, savedName)

	// Open the uploaded file
	src, err := fileHeader.Open()
	if err != nil {
		return "", fmt.Errorf("failed to open uploaded file: %w", err)
	}
	defer src.Close()

	// Create the destination file
	dst, err := os.OpenFile(destPath, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return "", fmt.Errorf("failed to create destination file: %w", err)
	}
	written, copyErr := io.Copy(dst, src)
	closeErr := dst.Close()
	if copyErr != nil || closeErr != nil || written != fileHeader.Size {
		os.Remove(destPath)
		return "", fmt.Errorf("incomplete upload")
	}
	return savedName, nil
}
