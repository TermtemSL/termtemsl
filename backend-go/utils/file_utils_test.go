package utils

import (
	"strings"
	"testing"
)

func TestVideoHeaders(t *testing.T) {
	for _, test := range []struct {
		name, header string
		valid        bool
	}{
		{"ขอโทษ.mp4", "0000ftypisom", true},
		{"Camera.MOV", "0000moov0000", true},
		{"clip.AVI", "RIFF0000AVI ", true},
		{"clip.mkv", "\x1aE\xdf\xa3abcdefgh", true},
		{"clip.webm", "\x1aE\xdf\xa3abcdefgh", true},
		{"fake.webm", "0000ftypisom", false},
		{"cut.mp4", "0000ftyp", false},
		{"bad\r\nname.mp4", "0000ftypisom", false},
		{"../a.mov", "0000ftypisom", false},
		{"bad.txt", "0000ftypisom", false},
	} {
		if (IsValidVideo(test.name) && HasVideoHeader(test.name, strings.NewReader(test.header))) != test.valid {
			t.Errorf("incorrect result for %q", test.name)
		}
	}
}
