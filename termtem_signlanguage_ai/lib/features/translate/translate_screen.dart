import 'dart:async';

import 'utils/video_preview.dart';
import 'camera/camera_screen.dart';
import 'history_screen.dart';
import '../../services/auth_scope.dart';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart' as fp;
import 'package:video_player/video_player.dart';

import '../../shared/widgets/termtem_header.dart';
import '../../core/theme/app_colors.dart';
import '../../services/api_service.dart';
import 'utils/confidence_utils.dart';
import 'widgets/video_upload_card.dart';
import 'widgets/translation_result_card.dart';
import 'widgets/hint_bubble.dart';

/// Translate feature — root screen and state orchestrator.
///
/// Owns all business / state for this feature:
///   - [selectedVideo], [videoController]  (video lifecycle)
///   - [predictionText], [confidence], [mode]  (translation result)
///   - [isLoading]  (upload progress)
///   - [pickVideoForReview], [uploadAndTranslate], [clearSelectedVideo]
///
/// Extracted widgets ([VideoUploadCard], [TranslationResultCard],
/// [HintBubble]) receive data + callbacks via constructor
/// parameters and contain no business logic.
class TranslateScreen extends StatefulWidget {
  const TranslateScreen({super.key});

  @override
  State<TranslateScreen> createState() => _TranslateScreenState();
}

class _TranslateScreenState extends State<TranslateScreen> {
  // ── State ──────────────────────────────────────────────────────────────────
  String predictionText = 'No translation yet';
  double confidence = 0.0;
  String mode = '-';
  bool isLoading = false;
  bool isPicking = false;
  ApiService? _api;
  ApiService? _liveApi;
  bool _cameraClip = false;
  bool _saveHistory = false;
  String? _saveNote;

  fp.PlatformFile? selectedVideo;
  VideoPlayerController? videoController;

  // ── Lifecycle ──────────────────────────────────────────────────────────────

  bool get _isVisible =>
      Visibility.of(context) && ModalRoute.isCurrentOf(context) != false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A hidden tab is still mounted. Pause the video preview when switching
    // tabs or opening another route, but let an upload finish in memory.
    final player = videoController;
    if (!_isVisible && player != null && player.value.isPlaying) {
      unawaited(player.pause());
    }
  }

  @override
  void dispose() {
    _api?.close();
    _liveApi?.close();
    _liveApi = null;
    unawaited(_release(videoController, _cameraClip ? selectedVideo : null));
    super.dispose();
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  // Only delete temporary files created by our camera. The user's selected
  // video belongs to them and must stay in their photo library.
  Future<void> _release(
    VideoPlayerController? player,
    fp.PlatformFile? clip,
  ) async {
    try {
      await player?.dispose();
    } finally {
      if (clip != null) await releaseCameraClip(clip);
    }
  }

  Future<fp.PlatformFile?> _openCamera({required bool live}) async {
    final auth = AuthScope.of(context);
    final api = ApiService(tokenProvider: auth.accessToken);
    _liveApi = api;
    try {
      return await Navigator.of(context).push<fp.PlatformFile>(
        MaterialPageRoute(
          builder: (_) => CameraScreen(
            live: live,
            onWindow: (file) async {
              final result = await api.uploadSelectedVideo(
                file,
                source: 'live',
              );
              final prediction = result['data']['prediction'];
              final score = (prediction['confidence'] * 100).round();
              return "${prediction['label']} · $score% · ${prediction['mode']}";
            },
          ),
        ),
      );
    } finally {
      if (_liveApi != null) api.close();
      _liveApi = null;
    }
  }

  Future<void> pickVideoForReview({
    bool camera = false,
    bool live = false,
  }) async {
    if (isPicking || isLoading) return;
    setState(() => isPicking = true);
    try {
      await videoController?.pause();
      // The user may have left Translate while the player was pausing.
      if (!mounted || !_isVisible) return;
      final file = camera
          ? await _openCamera(live: live)
          : await ApiService.pickVideo();
      if (file == null) return;
      if (!mounted || file.size > ApiService.maxVideoBytes) {
        if (camera) await releaseCameraClip(file);
        if (!mounted || !_isVisible) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Video exceeds 32 MiB. Choose a shorter clip.'),
          ),
        );
        return;
      }
      VideoPlayerController? controller;
      try {
        controller = await createVideoPreview(file);
      } catch (_) {
        if (camera) await releaseCameraClip(file);
        rethrow;
      }
      if (!mounted) {
        await _release(controller, camera ? file : null);
        return;
      }
      final previous = videoController;
      final previousClip = _cameraClip ? selectedVideo : null;
      setState(() {
        _cameraClip = camera;
        _saveNote = null;
        selectedVideo = file;
        videoController = controller;
        predictionText = 'Video selected. Ready to translate.';
        confidence = 0;
        mode = '-';
      });
      await _release(previous, previousClip);
    } catch (error) {
      if (mounted && _isVisible) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is ApiException
                  ? error.message
                  : 'Could not open the selected video.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => isPicking = false);
    }
  }

  Future<void> uploadAndTranslate() async {
    if (isLoading || isPicking) return;
    if (selectedVideo == null) {
      await pickVideoForReview();
      if (selectedVideo == null) return;
    }

    if (!mounted) return;
    final auth = AuthScope.of(context);
    _api ??= ApiService(tokenProvider: auth.accessToken);
    setState(() {
      isLoading = true;
      _saveNote = null;
      predictionText = 'Processing video...';
      confidence = 0.0;
      mode = '-';
    });

    try {
      final response = await _api!.uploadSelectedVideo(
        selectedVideo!,
        source: _cameraClip ? 'camera' : 'upload',
        saveHistory: _saveHistory,
      );
      if (!mounted) return;
      final prediction = response['data']['prediction'];

      setState(() {
        predictionText = prediction['label'] ?? 'Unknown';
        confidence = (prediction['confidence'] ?? 0.0).toDouble();
        mode = prediction['mode'] ?? '-';
        _saveNote = switch (response['history_status']) {
          'saved' => 'Saved to your translation history.',
          'unavailable' => 'Translated, but history could not be saved.',
          _ when _saveHistory => 'This result was not saved.',
          _ => null,
        };
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        predictionText = e is ApiException
            ? e.message
            : 'Could not process video. Please sign in again or retry.';
        confidence = 0.0;
        mode = 'error';
      });
    } finally {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  Future<void> clearSelectedVideo() async {
    if (isLoading || isPicking) return;
    final previous = videoController;
    final previousClip = _cameraClip ? selectedVideo : null;
    setState(() {
      _cameraClip = false;
      _saveNote = null;
      selectedVideo = null;
      videoController = null;
      predictionText = 'No translation yet';
      confidence = 0.0;
      mode = '-';
    });
    await _release(previous, previousClip);
  }

  void _togglePlayback() {
    setState(() {
      videoController!.value.isPlaying
          ? videoController!.pause()
          : videoController!.play();
    });
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final busy = isLoading || isPicking;
    final confidenceColor = getConfidenceColor(confidence);
    final confidenceLevel = getConfidenceLevel(confidence);

    return Material(
      color: AppColors.background,
      child: Column(
        children: [
          const TermtemHeader(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── page title ──────────────────────────────────────────
                  const Text(
                    'Translate Signs',
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textDark,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Upload a video, record a sign or start live translation.',
                    style: TextStyle(color: AppColors.textSoft, fontSize: 16),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        icon: const Icon(Icons.videocam_outlined),
                        label: const Text('Record clip'),
                        onPressed: busy
                            ? null
                            : () => pickVideoForReview(camera: true),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.sensors),
                        label: const Text('Live translation'),
                        onPressed: busy
                            ? null
                            : () =>
                                  pickVideoForReview(camera: true, live: true),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.history),
                        label: const Text('History'),
                        onPressed: busy
                            ? null
                            : () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const HistoryScreen(),
                                ),
                              ),
                      ),
                    ],
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: _saveHistory,
                    onChanged: busy
                        ? null
                        : (value) => setState(() => _saveHistory = value),
                    title: const Text('Save predictions to history'),
                    subtitle: const Text(
                      'Only the result and clip details are saved. Live and mock results are excluded.',
                    ),
                  ),
                  const SizedBox(height: 12),

                  // ── upload card ─────────────────────────────────────────
                  VideoUploadCard(
                    selectedVideo: selectedVideo,
                    videoController: videoController,
                    mode: mode,
                    isLoading: isLoading || isPicking,
                    onPickVideo: pickVideoForReview,
                    onTranslate: isLoading || isPicking || selectedVideo == null
                        ? null
                        : uploadAndTranslate,
                    onClear: clearSelectedVideo,
                    onTogglePlayback: _togglePlayback,
                  ),
                  const SizedBox(height: 24),

                  // ── result card ─────────────────────────────────────────
                  TranslationResultCard(
                    predictionText: predictionText,
                    confidence: confidence,
                    mode: mode,
                    confidenceColor: confidenceColor,
                    confidenceLevel: confidenceLevel,
                  ),
                  const SizedBox(height: 24),

                  if (_saveNote != null) ...[
                    Text(
                      _saveNote!,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 16),
                  ],
                  // ── hint bubble ─────────────────────────────────────────
                  const HintBubble(),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
