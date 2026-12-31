import 'dart:io';

Future<void> discardCameraFile(String path) async {
  try {
    await File(path).delete();
  } on FileSystemException {
    // The OS may have already removed the camera's temporary file.
  }
}
