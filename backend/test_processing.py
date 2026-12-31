"""Run in the AI container with python - < backend/test_processing.py."""
import io
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import AsyncMock, Mock, patch

import numpy as np
from fastapi import Request, Response, UploadFile

os.environ["PREDICTION_MODE"] = "mock"

from app import main
from app.routes import video_routes
from app.services import mediapipe_service as media
from app.utils import file_utils


# Header fixtures are enough for the unit tests. smoke_test.py decodes a real clip.
WEBM = b"\x1aE\xdf\xa3" + bytes(8)
MP4 = bytes(4) + b"ftyp" + bytes(4)
AVI = b"RIFF" + bytes(4) + b"AVI "


def upload(name="capture.webm", data=WEBM):
    return UploadFile(file=io.BytesIO(data), filename=name)


class UploadTests(unittest.TestCase):
    def test_supported_formats_and_generated_paths(self):
        for extension, data in [("mp4", MP4), ("mov", MP4), ("avi", AVI),
                                ("mkv", WEBM), ("WEBM", WEBM)]:
            with self.subTest(extension=extension), TemporaryDirectory() as directory:
                clip = upload("../private." + extension, data)
                saved = Path(file_utils.save_upload_file(clip, directory))
                self.assertEqual(saved, Path(directory) / ("clip." + extension.lower()))
                self.assertEqual(saved.read_bytes(), data)

    def test_invalid_empty_and_oversized_files(self):
        cases = [upload("test.txt"), upload(data=b""), upload(data=MP4),
                 upload(data=WEBM + b"extra")]
        with patch.object(file_utils, "MAX_VIDEO_BYTES", len(WEBM)):
            for clip in cases:
                with TemporaryDirectory() as directory, self.assertRaises(file_utils.VideoInputError):
                    file_utils.save_upload_file(clip, directory)

    def test_private_files_deleted_on_success_and_model_failure(self):
        service = video_routes.video_service
        paths = []

        def extract(path, video_id):
            clip = Path(path)
            self.assertEqual(clip.read_bytes(), WEBM)
            landmarks = clip.with_name(video_id + ".json")
            landmarks.write_text("[]")
            paths.extend([clip, landmarks])
            return 1, True, str(landmarks)

        with patch.object(service.mediapipe_service, "extract_landmarks", extract):
            result = video_routes.upload_video(Response(), upload())
            self.assertTrue(result.success)
            self.assertEqual(result.data.coordinates_file, "")
            self.assertFalse(any(path.exists() for path in paths))

            with patch.object(service.prediction_service, "predict",
                              side_effect=RuntimeError("private internal path")):
                result = video_routes.upload_video(Response(), upload())
            self.assertFalse(result.success)
            self.assertNotIn("private", result.message)
            self.assertEqual(len(paths), 4)
            self.assertFalse(any(path.exists() for path in paths))

    def test_no_landmarks_skips_prediction(self):
        service = video_routes.video_service
        with patch.object(service.mediapipe_service, "extract_landmarks", return_value=(2, False, "")), \
             patch.object(service.prediction_service, "predict") as predict:
            result = video_routes.upload_video(Response(), upload())
        predict.assert_not_called()
        self.assertFalse(result.success)
        self.assertIn("No pose or hand landmarks", result.message)


class DecoderTests(unittest.TestCase):
    def setUp(self):
        self.capture = Mock()
        self.capture.get.return_value = 0  # WebM can omit metadata.
        self.capture.read.return_value = (True, np.zeros((4, 4, 3), dtype=np.uint8))
        capture_patch = patch.object(media.cv2, "VideoCapture", return_value=self.capture)
        holistic_patch = patch.object(media.mp_holistic, "Holistic")
        capture_patch.start()
        holistic_patch.start()
        self.addCleanup(capture_patch.stop)
        self.addCleanup(holistic_patch.stop)

    def check_released(self, error):
        with self.assertRaises(error):
            media.MediaPipeService().extract_landmarks("clip.webm", "test")
        self.capture.release.assert_called_once()

    def test_resolution_checked_before_decode(self):
        self.capture.get.return_value = 2048
        self.check_released(file_utils.VideoInputError)
        self.capture.read.assert_not_called()

    def test_real_resolution_checked_when_metadata_is_missing(self):
        self.capture.read.return_value = (True, np.zeros((1, 1921, 3), dtype=np.uint8))
        self.check_released(file_utils.VideoInputError)

    def test_frame_limit_without_metadata(self):
        with patch.object(media, "MAX_FRAMES", 0):
            self.check_released(file_utils.VideoInputError)

    def test_soft_timeout(self):
        with patch.object(media, "monotonic", side_effect=[0, media.MAX_EXTRACTION_SECONDS]):
            self.check_released(TimeoutError)

    def test_exception_during_decode(self):
        self.capture.read.side_effect = RuntimeError
        self.check_released(RuntimeError)


class RequestLimitTests(unittest.IsolatedAsyncioTestCase):
    async def test_rejects_bad_requests_before_reading_files(self):
        cases = [
            ([], 411),
            ([(b"content-length", str(main.MAX_REQUEST_BYTES + 1).encode())], 413),
            ([(b"origin", b"https://example.com")], 403),
        ]
        handler = AsyncMock()
        for headers, expected in cases:
            request = Request({"type": "http", "method": "POST", "path": "/", "headers": headers})
            result = await main.limit_uploads(request, handler)
            self.assertEqual(result.status_code, expected)
        handler.assert_not_called()

    async def test_rejects_busy_uploads_and_releases_slot_on_error(self):
        request = Request({"type": "http", "method": "POST", "headers": [(b"content-length", b"4")]})
        handler = AsyncMock(side_effect=RuntimeError)
        with main.upload_slots, main.upload_slots:
            result = await main.limit_uploads(request, handler)
            self.assertEqual(result.status_code, 429)
            handler.assert_not_called()
        with self.assertRaises(RuntimeError):
            await main.limit_uploads(request, handler)
        with main.upload_slots:
            self.assertTrue(main.upload_slots.acquire(blocking=False))
            main.upload_slots.release()


if __name__ == "__main__":
    unittest.main()
