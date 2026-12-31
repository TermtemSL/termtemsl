import json
import os
from time import monotonic
from typing import Tuple

import cv2
import mediapipe as mp

from ..utils.file_utils import VideoInputError

mp_holistic = mp.solutions.holistic
MAX_FRAMES = 600
MAX_EXTRACTION_SECONDS = 90


def check_resolution(width, height):
    # Portrait videos have their short side first.
    if max(width, height) > 1920 or min(width, height) > 1080:
        raise VideoInputError("Video resolution exceeds 1080p")


class MediaPipeService:
    def extract_landmarks(self, video_path: str, video_id: str) -> Tuple[int, bool, str]:
        deadline = monotonic() + MAX_EXTRACTION_SECONDS
        cap = cv2.VideoCapture(video_path)
        try:
            if not cap.isOpened():
                return 0, False, ""
            check_resolution(cap.get(cv2.CAP_PROP_FRAME_WIDTH), cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
            landmarks_data, landmarks_detected = self._read_frames(cap, deadline)
        finally:
            cap.release()

        # Save next to the clip so both files share the same cleanup scope.
        output_filepath = os.path.join(os.path.dirname(video_path), f"{video_id}.json")
        with open(output_filepath, "x", encoding="utf-8") as output:
            json.dump(landmarks_data, output)
        return len(landmarks_data), landmarks_detected, output_filepath

    def _read_frames(self, cap, deadline):
        frame_count = 0
        landmarks_data = []
        landmarks_detected = False

        with mp_holistic.Holistic(
            min_detection_confidence=0.5,
            min_tracking_confidence=0.5
        ) as holistic:
            while cap.isOpened():
                if monotonic() >= deadline:
                    raise TimeoutError
                ret, frame = cap.read()
                if not ret:
                    break

                # WebM metadata may be missing. Check the actual frames too.
                check_resolution(*frame.shape[:2])
                frame_count += 1
                if frame_count > MAX_FRAMES:
                    raise VideoInputError(f"Video exceeds {MAX_FRAMES} frames")

                # Convert BGR to RGB
                image = cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)
                image.flags.writeable = False
                
                # Make prediction
                results = holistic.process(image)
                
                frame_data = {"frame": frame_count}
                
                # Pose landmarks
                if results.pose_landmarks:
                    landmarks_detected = True
                    frame_data["pose"] = [{"x": lm.x, "y": lm.y, "z": lm.z, "visibility": lm.visibility} for lm in results.pose_landmarks.landmark]
                
                # Left hand landmarks
                if results.left_hand_landmarks:
                    landmarks_detected = True
                    frame_data["left_hand"] = [{"x": lm.x, "y": lm.y, "z": lm.z} for lm in results.left_hand_landmarks.landmark]
                
                # Right hand landmarks
                if results.right_hand_landmarks:
                    landmarks_detected = True
                    frame_data["right_hand"] = [{"x": lm.x, "y": lm.y, "z": lm.z} for lm in results.right_hand_landmarks.landmark]
                
                landmarks_data.append(frame_data)

        return landmarks_data, landmarks_detected
