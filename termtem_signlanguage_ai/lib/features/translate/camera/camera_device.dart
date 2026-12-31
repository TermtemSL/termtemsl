import 'dart:async';

import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../services/api_service.dart';
import 'clip_native.dart' if (dart.library.js_interop) 'clip_web.dart';

/// A small boundary around the plugin so tests can run without a webcam.
abstract interface class CameraDevice {
  Future<void> open({required bool switchLens, required VoidCallback onError});
  bool get canSwitch;
  Widget get preview;
  Future<void> start();
  Future<PlatformFile> stop();
  Future<void> close();
}

class PluginCameraDevice implements CameraDevice {
  PluginCameraDevice({this.retainForPreview = true});

  final bool retainForPreview;
  CameraController? _controller;
  List<CameraDescription> _lenses = [];
  int _index = 0;

  @override
  bool get canSwitch => _lenses.length > 1;

  @override
  Widget get preview => CameraPreview(_controller!);

  @override
  Future<void> open({
    required bool switchLens,
    required VoidCallback onError,
  }) async {
    if (switchLens && canSwitch) {
      _index = (_index + 1) % _lenses.length;
    } else {
      _lenses = await availableCameras();
      if (_lenses.isEmpty) throw CameraException('cameraNotFound', null);
      _index = _lenses.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
      );
      if (_index < 0) _index = 0;
    }

    final camera = CameraController(
      _lenses[_index],
      ResolutionPreset.medium,
      enableAudio: false,
    );
    _controller = camera;
    await camera.initialize();
    camera.addListener(() {
      if (camera.value.hasError) onError();
    });
    if (camera.value.hasError) onError();
  }

  @override
  Future<void> start() =>
      _controller!.startVideoRecording(enablePersistentRecording: false);

  @override
  Future<PlatformFile> stop() async {
    // A browser recorder can fail to emit its final chunk. Don't keep the
    // camera open indefinitely, and discard a file arriving after timeout.
    final pending = _controller!.stopVideoRecording();
    final XFile file;
    try {
      file = await pending.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      unawaited(
        pending.then(
          (file) => discardCameraFile(file.path),
          onError: (Object _) {},
        ),
      );
      rethrow;
    }
    return _readClip(file, retainForPreview: retainForPreview);
  }

  @override
  Future<void> close() async {
    final camera = _controller;
    _controller = null;
    await camera?.dispose();
  }
}

// Only the camera adapter owns these temporary files. A normal, user-picked
// PlatformFile must never be removed, even if it has the same name.
class _CameraClip extends PlatformFile {
  _CameraClip({
    required super.name,
    required super.size,
    super.path,
    super.bytes,
  });
}

Future<void> releaseCameraClip(PlatformFile file) async {
  if (file is _CameraClip && file.path != null) {
    await discardCameraFile(file.path!);
  }
}

/// Browser recordings have numeric names. Match their MIME type, including
/// when the browser adds a codec list after a semicolon.
String cameraFileName(XFile file) {
  final type = file.mimeType?.split(';').first.trim().toLowerCase();
  final extension = switch (type) {
    'video/webm' => 'webm',
    'video/mp4' => 'mp4',
    'video/quicktime' => 'mov',
    _ => file.name.split('.').last.toLowerCase(),
  };
  if (!const {'webm', 'mp4', 'mov'}.contains(extension)) {
    throw CameraException('cameraNotSupported', null);
  }
  return 'camera.$extension';
}

Future<PlatformFile> _readClip(
  XFile source, {
  required bool retainForPreview,
}) async {
  const limit = ApiService.maxVideoBytes;
  var keepForPreview = false;
  try {
    final name = cameraFileName(source);
    if (await source.length() > limit) throw CameraException('tooLarge', null);
    final bytes = await source.readAsBytes();
    if (bytes.isEmpty) throw CameraException('emptyVideo', null);
    if (bytes.length > limit) throw CameraException('tooLarge', null);
    // Web previews use bytes. Live clips are deleted before the network
    // request starts, even when the server might take a while to respond.
    keepForPreview = !kIsWeb && retainForPreview;
    return _CameraClip(
      name: name,
      size: bytes.length,
      bytes: bytes,
      path: keepForPreview ? source.path : null,
    );
  } finally {
    if (!keepForPreview) await discardCameraFile(source.path);
  }
}
