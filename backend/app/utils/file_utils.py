import os
import uuid
from fastapi import UploadFile

MAX_VIDEO_BYTES = 32 * 1024 * 1024
VIDEO_EXTENSIONS = {".mp4", ".mov", ".avi", ".mkv", ".webm"}


class VideoInputError(ValueError):
    """Only use fixed, user-safe messages for invalid video input."""


def generate_video_id() -> str:
    return str(uuid.uuid4())


def has_video_header(extension: str, header: bytes) -> bool:
    # Match Go's header check. OpenCV still has to decode the clip.
    if len(header) < 12:
        return False
    if extension in {".webm", ".mkv"}:
        return header[:4] == b"\x1aE\xdf\xa3"
    if extension == ".avi":
        return header[:4] == b"RIFF" and header[8:12] == b"AVI "
    return header[4:8] == b"ftyp" or (extension == ".mov" and header[4:8] == b"moov")


def save_upload_file(upload_file: UploadFile, directory: str) -> str:
    extension = os.path.splitext(upload_file.filename or "")[1].lower()
    if extension not in VIDEO_EXTENSIONS:
        raise VideoInputError("Please upload a .mp4, .mov, .avi, .mkv or .webm video")

    # Never use a client-provided path on the server.
    filepath = os.path.join(directory, "clip" + extension)
    size = 0
    with open(filepath, "xb") as output:
        while chunk := upload_file.file.read(1024 * 1024):
            if size == 0 and not has_video_header(extension, chunk):
                raise VideoInputError("Video header does not match the file type")
            size += len(chunk)
            if size > MAX_VIDEO_BYTES:
                raise VideoInputError("Video exceeds 32 MiB")
            output.write(chunk)
    if not size:
        raise VideoInputError("Video is empty")
    return filepath
