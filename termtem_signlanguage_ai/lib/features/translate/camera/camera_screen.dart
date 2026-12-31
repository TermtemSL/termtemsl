import 'dart:async';

import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../services/api_service.dart';
import 'camera_device.dart';

export 'camera_device.dart' show releaseCameraClip;

class CameraScreen extends StatefulWidget {
  const CameraScreen({
    super.key,
    required this.live,
    required this.onWindow,
    this.device,
  });

  final bool live;
  final Future<String> Function(PlatformFile file) onWindow;
  final CameraDevice? device;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

enum _Phase {
  opening,
  ready,
  starting,
  recording,
  finishing,
  processing,
  stopping,
  off,
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  late final _camera =
      widget.device ?? PluginCameraDevice(retainForPreview: !widget.live);
  _Phase _phase = _Phase.off;
  Timer? _timer;
  Completer<void>? _endClip;
  Future<void>? _closing;
  String? _error;
  String? _prediction;
  int _windows = 0;
  int _elapsedMs = 0;
  bool _disposed = false;

  bool get _cancelled =>
      _disposed || _phase == _Phase.stopping || _phase == _Phase.off;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A permission prompt can briefly take focus while opening the camera.
    if (state == AppLifecycleState.resumed ||
        (state == AppLifecycleState.inactive && _phase == _Phase.opening)) {
      return;
    }
    _cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    _cancel();
    super.dispose();
  }

  void _show(_Phase phase) {
    if (!_disposed) setState(() => _phase = phase);
  }

  Future<void> _open({bool switchLens = false}) async {
    if (_phase != _Phase.off && _phase != _Phase.ready) return;
    _error = null;
    _prediction = null;
    _windows = 0;
    _show(_Phase.opening);
    try {
      if (switchLens) await _close();
      if (_cancelled) return;
      _closing = null;
      await _camera.open(
        switchLens: switchLens,
        onError: () => _cancel('The camera disconnected. Check your device.'),
      );
      if (!_cancelled) _show(_Phase.ready);
    } catch (error) {
      _cancel(_message(error));
    } finally {
      if (_cancelled) await _turnOff();
    }
  }

  void _endRecording() {
    _timer?.cancel();
    if (_endClip?.isCompleted == false) _endClip!.complete();
  }

  void _cancel([String? reason]) {
    if (_phase == _Phase.stopping || _phase == _Phase.off) return;
    final previous = _phase;
    _error = reason;
    _show(_Phase.stopping);
    _endRecording();
    // Opening and recording finish their current hardware operation before
    // disposal. During a network request we can release the camera right now.
    if (previous == _Phase.ready) unawaited(_turnOff());
    if (previous == _Phase.processing) unawaited(_close());
  }

  Future<void> _close() => _closing ??= Future<void>.microtask(() async {
    try {
      await _camera.close();
    } catch (_) {
      _error ??= 'Unable to close the camera. Please reopen this screen.';
    }
  });

  Future<void> _turnOff() async {
    await _close();
    _show(_Phase.off);
  }

  Future<void> _record() async {
    if (_phase != _Phase.ready) return;
    final duration = Duration(seconds: widget.live ? 2 : 10);
    PlatformFile? review;
    try {
      while (!_cancelled) {
        _show(_Phase.starting);
        await _camera.start();
        if (!_cancelled) {
          _show(_Phase.recording);
          _endClip = Completer<void>();
          _timer = Timer(duration, _endRecording);
          await _endClip!.future;
          _endClip = null;
          if (!_cancelled) _show(_Phase.finishing);
        }
        // Even a cancelled recording must be finalized before closing the
        // camera. Never send the partial clip or pass it back for review.
        final clip = await _camera.stop();
        if (!_cancelled && !widget.live) {
          review = clip;
          break;
        }
        try {
          if (!_cancelled) await _translate(clip);
        } finally {
          await releaseCameraClip(clip);
        }
      }
    } catch (error) {
      _cancel(_message(error));
    } finally {
      _endRecording();
      await _close();
    }
    if (review != null && !_cancelled && mounted) {
      Navigator.of(context).pop(review);
    } else {
      if (review != null) await releaseCameraClip(review);
      _show(_Phase.off);
    }
  }

  Future<void> _translate(PlatformFile clip) async {
    _show(_Phase.processing);
    // Await one round trip before capturing again. This bounds memory and
    // prevents slow predictions from arriving out of order.
    final watch = Stopwatch()..start();
    String result;
    try {
      result = await widget.onWindow(clip);
    } on ApiException catch (error) {
      if (error.statusCode != 422) rethrow;
      result = 'Try signing again with both hands in view.';
    }
    if (_cancelled) return;
    setState(() {
      _windows++;
      _prediction = result;
      _elapsedMs = watch.elapsedMilliseconds;
    });
  }

  String _message(Object error) {
    if (error is ApiException) return error.message;
    if (error is CameraException) {
      switch (error.code) {
        case 'CameraAccessDenied':
        case 'CameraAccessDeniedWithoutPrompt':
        case 'CameraAccessRestricted':
        case 'NotAllowedError':
          return 'Allow camera access in your browser or device settings, then try again.';
        case 'cameraNotFound':
        case 'NotFoundError':
          return 'No camera found. Connect a camera or choose a video instead.';
        case 'cameraNotSupported':
        case 'cameraType':
        case 'cameraSecurity':
          return 'Use a browser that supports camera recording over HTTPS or localhost.';
        case 'tooLarge':
          return 'Video exceeds 32 MiB. Record a shorter clip.';
        case 'emptyVideo':
          return 'The clip was empty. Record a little longer.';
      }
    }
    return 'Camera unavailable. Close other camera apps or choose a video instead.';
  }

  String get _status => switch (_phase) {
    _Phase.opening => 'Opening camera…',
    _Phase.ready => 'Keep both hands and your upper body in view.',
    _Phase.starting => 'Starting camera…',
    _Phase.recording =>
      widget.live ? 'Recording · Sign now' : 'Recording · Up to 10 seconds',
    _Phase.finishing => 'Finishing clip…',
    _Phase.processing => 'Translating · Wait for the next recording',
    _Phase.stopping => 'Stopping…',
    _Phase.off => _error ?? 'Camera off',
  };

  @override
  Widget build(BuildContext context) {
    final preview = !_cancelled && _phase != _Phase.opening && _closing == null;
    return PopScope<PlatformFile>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancel();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          title: Text(widget.live ? 'Live translation' : 'Record a sign'),
          actions: [
            if (_phase == _Phase.ready && _camera.canSwitch)
              IconButton(
                tooltip: 'Switch camera',
                icon: const Icon(Icons.cameraswitch_outlined),
                onPressed: () => _open(switchLens: true),
              ),
          ],
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: ColoredBox(
                        color: AppColors.textDark,
                        child: SizedBox(
                          width: double.infinity,
                          height: MediaQuery.sizeOf(context).height * 0.42,
                          child: Center(
                            child: preview
                                ? _camera.preview
                                : const Icon(
                                    Icons.videocam_off_outlined,
                                    size: 48,
                                    color: AppColors.surface,
                                  ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _status,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _phase == _Phase.recording || _error != null
                            ? AppColors.primary
                            : AppColors.textDark,
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _controls(),
                    if (_prediction != null) ...[
                      const SizedBox(height: 16),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _prediction!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.secondary,
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Text('Clip $_windows · Server round trip $_elapsedMs ms'),
                    ],
                    const SizedBox(height: 16),
                    Text(
                      widget.live
                          ? 'Live mode sends one silent 2-second clip at a time. Recording pauses during translation.'
                          : 'Record up to 10 seconds without audio. Review your clip before sending it.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.textSoft),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _controls() {
    final (label, icon, action) = switch (_phase) {
      _Phase.off => ('Reopen camera', Icons.videocam_outlined, () => _open()),
      _Phase.ready => (
        widget.live ? 'Start live' : 'Record',
        Icons.fiber_manual_record,
        _record,
      ),
      _Phase.recording when !widget.live => (
        'Stop and review',
        Icons.stop,
        _endRecording,
      ),
      _Phase.starting ||
      _Phase.recording ||
      _Phase.finishing ||
      _Phase.processing when widget.live => ('Stop live', Icons.stop, _cancel),
      _ => (null, null, null),
    };
    if (label == null) return const LinearProgressIndicator();
    return FilledButton.icon(
      onPressed: action,
      icon: Icon(icon),
      label: Text(label),
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.primary,
        minimumSize: const Size(196, 48),
      ),
    );
  }
}
