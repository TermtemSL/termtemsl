package services

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"mime/multipart"
	"net/http"
	"strings"
	"time"
	"unicode"

	"project-backend/model"
)

var (
	ErrAIBusy          = errors.New("AI processor busy")
	ErrAIUnavailable   = errors.New("AI service unavailable")
	ErrAITimeout       = errors.New("AI processing timed out")
	ErrAIResponse      = errors.New("invalid AI service response")
	ErrVideoProcessing = errors.New("video could not be processed")
)

type AIClient struct {
	baseURL    string
	httpClient *http.Client
}

func NewAIClient(baseURL string) *AIClient {
	return &AIClient{baseURL: baseURL, httpClient: &http.Client{
		Timeout: 120 * time.Second,
		// Never forward uploaded video to a redirected destination.
		CheckRedirect: func(_ *http.Request, _ []*http.Request) error { return http.ErrUseLastResponse },
	}}
}

func (a *AIClient) ProcessVideo(ctx context.Context, filename string, video io.Reader) (*model.VideoUploadResponse, error) {
	// Translate Go's public "video" field to Python's existing "file" contract.
	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	part, err := writer.CreateFormFile("file", filename)
	if err != nil {
		return nil, ErrVideoProcessing
	}
	if _, err = io.Copy(part, video); err != nil {
		return nil, ErrVideoProcessing
	}
	if err = writer.Close(); err != nil {
		return nil, ErrVideoProcessing
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, a.baseURL+"/api/video/upload", &body)
	if err != nil {
		return nil, ErrAIUnavailable
	}
	request.Header.Set("Content-Type", writer.FormDataContentType())
	// Supabase tokens and database credentials are not forwarded to Python.
	response, err := a.httpClient.Do(request)
	if err != nil {
		if errors.Is(err, context.DeadlineExceeded) {
			return nil, ErrAITimeout
		}
		return nil, ErrAIUnavailable
	}
	defer response.Body.Close()
	switch response.StatusCode {
	case 400, 413, 415, 422:
		return nil, ErrVideoProcessing
	case 429:
		return nil, ErrAIBusy
	case 504:
		return nil, ErrAITimeout
	}
	if response.StatusCode != http.StatusOK {
		return nil, ErrAIUnavailable
	}
	const maxResponse = 1 << 20
	raw, err := io.ReadAll(io.LimitReader(response.Body, maxResponse+1))
	if err != nil || len(raw) > maxResponse {
		return nil, ErrAIResponse
	}
	// Pointers distinguish a missing value from a valid zero confidence.
	var responseData struct {
		Success *bool `json:"success"`
		Data    *struct {
			VideoID           string `json:"video_id"`
			FrameCount        int    `json:"frame_count"`
			LandmarksDetected bool   `json:"landmarks_detected"`
			Prediction        struct {
				Label      string   `json:"label"`
				Confidence *float64 `json:"confidence"`
				Mode       string   `json:"mode"`
			} `json:"prediction"`
		} `json:"data"`
	}
	if json.Unmarshal(raw, &responseData) != nil || responseData.Success == nil {
		return nil, ErrAIResponse
	}
	// Python's legacy endpoint returns HTTP 200 even for processing failures.
	if !*responseData.Success {
		return nil, ErrVideoProcessing
	}
	data := responseData.Data
	if data == nil || data.FrameCount < 1 || data.FrameCount > 600 || !data.LandmarksDetected {
		return nil, ErrAIResponse
	}
	p := data.Prediction
	if strings.TrimSpace(p.Label) == "" || len([]rune(p.Label)) > 128 || strings.IndexFunc(p.Label, unicode.IsControl) >= 0 ||
		p.Confidence == nil || *p.Confidence < 0 || *p.Confidence > 1 ||
		(p.Mode != "model" && p.Mode != "mock") {
		return nil, ErrAIResponse
	}
	// Copy only public fields. Python's local paths and error messages stay private.
	return &model.VideoUploadResponse{
		Success: true,
		Message: "Video processed successfully",
		Data: &model.VideoUploadData{
			VideoID: data.VideoID, Filename: filename, FrameCount: data.FrameCount,
			LandmarksDetected: true,
			Prediction:        model.PredictionData{Label: p.Label, Confidence: *p.Confidence, Mode: p.Mode},
		},
	}, nil
}
