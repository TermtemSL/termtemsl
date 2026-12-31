from threading import BoundedSemaphore

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

from .routes import video_routes
from .utils.file_utils import MAX_VIDEO_BYTES

app = FastAPI(
    title="TermtemSL API Backend",
    description="Backend API for Thai Sign Language AI",
    version="1.0.0"
)

# Leave room for multipart headers. Go sends a known-length request.
MAX_REQUEST_BYTES = MAX_VIDEO_BYTES + 1024 * 1024
upload_slots = BoundedSemaphore(2)


def reject(status: int, message: str):
    return JSONResponse({"success": False, "data": None, "message": message}, status)


@app.exception_handler(RequestValidationError)
async def invalid_request(request: Request, error: RequestValidationError):
    # FastAPI's default validation errors can echo the submitted field.
    return reject(422, "Provide a video in the file field")


@app.middleware("http")
async def limit_uploads(request: Request, call_next):
    if request.method != "POST":
        return await call_next(request)

    # Browser clients use Go. Only same-origin Swagger may post directly.
    origin = request.headers.get("origin")
    if origin and origin != f"{request.url.scheme}://{request.url.netloc}":
        return reject(403, "Cross-origin uploads are not allowed")

    # Check the whole body before FastAPI starts buffering multipart files.
    length = request.headers.get("content-length", "")
    if "transfer-encoding" in request.headers or not length.isdecimal():
        return reject(411, "A fixed Content-Length is required")
    if len(length) > 10 or int(length) > MAX_REQUEST_BYTES:
        return reject(413, "Upload is too large")
    if not upload_slots.acquire(blocking=False):
        return reject(429, "Processing is busy. Try again later")
    try:
        return await call_next(request)
    finally:
        upload_slots.release()


app.include_router(video_routes.router, prefix="/api/video", tags=["video"])

# Separate liveness check for Docker; model mode loads its model at startup.
@app.get("/health")
def health():
    return {"status": "ok"}

@app.get("/")
def read_root():
    return {"message": "Welcome to TermtemSL API Backend"}
