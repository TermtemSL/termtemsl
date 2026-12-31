import os
from tempfile import TemporaryDirectory

from fastapi import UploadFile
from dotenv import load_dotenv

from ..utils.file_utils import VideoInputError, generate_video_id, save_upload_file
from .mediapipe_service import MediaPipeService
from .mock_prediction_service import MockPredictionService
from .model_prediction_service import ModelPredictionService
from ..schemas.response_schema import VideoUploadData, PredictionData

load_dotenv()


class VideoService:
    def __init__(self):
        self.mediapipe_service = MediaPipeService()
        
        mode = os.getenv("PREDICTION_MODE", "mock").lower()
        if mode == "model":
            model_path = os.getenv("MODEL_PATH", "../models/lstm_model.keras")
            self.prediction_service = ModelPredictionService(model_path)
        elif mode == "mock":
            self.prediction_service = MockPredictionService()
        else:
            raise ValueError("PREDICTION_MODE must be model or mock")

    def process_video(self, upload_file: UploadFile) -> VideoUploadData:
        video_id = generate_video_id()

        # Both the clip and its landmarks are deleted even if prediction fails.
        with TemporaryDirectory(prefix="termtem-") as directory:
            filepath = save_upload_file(upload_file, directory)
            frame_count, landmarks_detected, coordinates_file = (
                self.mediapipe_service.extract_landmarks(filepath, video_id)
            )
            if frame_count == 0:
                raise VideoInputError("Video contains no readable frames")
            if not landmarks_detected:
                raise VideoInputError("No pose or hand landmarks detected in video")

            prediction_data = PredictionData(**self.prediction_service.predict(coordinates_file))
            if prediction_data.mode not in {"model", "mock"}:
                raise RuntimeError("Prediction failed")
            return VideoUploadData(
                video_id=video_id,
                filename=upload_file.filename,
                frame_count=frame_count,
                landmarks_detected=landmarks_detected,
                coordinates_file="",  # Keep the existing field without exposing a local path.
                prediction=prediction_data
            )
