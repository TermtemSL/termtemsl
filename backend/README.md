# TermtemSL Python inference service

FastAPI accepts one complete clip in the `file` field of `POST /api/video/upload`.
Each request starts a new MediaPipe session and returns a single prediction.
The service has no user authentication. Keep it on a private network and route
app requests through the [Go API](../backend-go/README.md).

## Run with Docker

For the full app, follow the [project setup](../README.md#installation-guide).
To work on inference alone, run these commands from the repository root.

```sh
docker compose up -d --build ai-python
docker compose ps ai-python
docker compose logs --tail=30 ai-python
```

- [Python health](http://127.0.0.1:8000/health) returns `{"status":"ok"}`.
- [Python API docs](http://127.0.0.1:8000/docs) let you test extraction directly.

Compose copies `models/lstm_model.keras` and `models/model_info.json` into the
image. The default mode loads the model and its Thai labels at startup.
For a mock test, set `AI_PREDICTION_MODE=mock` in the root `.env` and recreate
the service. Mock mode still runs MediaPipe and returns a random label. Restore
`model` and recreate the service before testing real predictions.

## Check a result

In the Python docs, use **Try it out** on `POST /api/video/upload`, choose a
short video with both hands and the upper body visible, and select **Execute**.
Check the actual **Server response**. A successful real prediction includes
`success: true`, a positive `frame_count`, `landmarks_detected: true` and
`prediction.mode: model`. A successful request can still have low confidence
or an incorrect prediction.

| Python response | Meaning |
| --- | --- |
| 200 and `success: false` | Processing failed. For example, the clip had no readable frames or landmarks. Go reports 422 for this case. |
| 403 | A browser tried to upload directly from a different origin. Use Go from Flutter. |
| 411 or 413 | A fixed Content-Length is required and the multipart request must be at most 33 MiB. |
| 422 | The expected upload field is missing or invalid. |
| 429 | Both processing slots are in use. Wait before retrying. |
| 504 | Landmark extraction took too long. Try a shorter clip. |

## Processing and privacy

1. `app/main.py` checks request size and limits each Python worker to two
   simultaneous uploads before FastAPI reads multipart data.
2. `app/utils/file_utils.py` checks the extension, file header and 32 MiB file
   limit. Supported formats are MP4, MOV, AVI, MKV and WebM. Codec support
   depends on the decoder in the image.
3. `app/services/mediapipe_service.py` reads up to 600 frames with a maximum
   size of 1920 × 1080 or 1080 × 1920. It checks a 90-second deadline between
   frames. This check cannot interrupt a single stalled native decoder call.
4. `app/services/video_service.py` gives the pose and hand landmark JSON to
   the configured predictor. It removes the temporary directory containing
   both the clip and JSON on return or error. The compatibility field
   `coordinates_file` is an empty string. Old Docker volumes from earlier
   versions may still contain files.

## Automated checks

Run these from the repository root while the AI container is running.
The commands below use a POSIX shell.

```sh
docker compose exec -T ai-python python -m pip check
docker compose exec -T ai-python python - < backend/test_processing.py
docker compose exec -T ai-python python - < backend/smoke_test.py
```

The unit tests check headers, request limits, frame limits, cleanup and
error handling in mock mode. The smoke tests check HTTP health, the upload
schema, real model inference on synthetic coordinates and rejection of
blank MP4 and WebM clips. A real sign-language video is still needed to
assess accuracy.

To stop Python, run `docker compose stop ai-python`. This also makes video
processing unavailable to Go until the service starts again.

## Run locally without Docker

Use Python 3.11. From the repository root on macOS or Linux, run the following.
Keep an existing `backend/.env` if you already have one.

```sh
cd backend
python3.11 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
cp -n .env.example .env
python -m uvicorn app.main:app --host 127.0.0.1 --port 8000 --no-access-log
```

On Windows use `py -3.11 -m venv .venv` and `.venv\Scripts\activate` in
Command Prompt. Copy `.env.example` to `.env` if needed. The Python
environment file uses `PREDICTION_MODE`, `MODEL_PATH` and `MODEL_INFO_PATH`.
