from fastapi import APIRouter, UploadFile, File, Response
from ..schemas.response_schema import VideoUploadResponse
from ..services.video_service import VideoService
from ..utils.file_utils import VideoInputError

router = APIRouter()
video_service = VideoService()

# A regular def lets FastAPI run the decoder off the HTTP event loop.
@router.post("/upload", response_model=VideoUploadResponse)
def upload_video(response: Response, file: UploadFile = File(...)):
    try:
        data = video_service.process_video(file)
        return VideoUploadResponse(
            success=True,
            data=data,
            message="Video processed successfully"
        )
    except VideoInputError as error:
        return VideoUploadResponse(success=False, message=str(error))
    except TimeoutError:
        response.status_code = 504
        return VideoUploadResponse(success=False, message="Video processing timed out")
    except Exception:
        # Library errors can contain file paths and other private details.
        return VideoUploadResponse(success=False, message="Video processing failed")
