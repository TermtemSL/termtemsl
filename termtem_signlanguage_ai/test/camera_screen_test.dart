import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:termtem_signlanguage_ai/features/translate/camera/camera_device.dart';
import 'package:termtem_signlanguage_ai/features/translate/camera/camera_screen.dart';
import 'package:termtem_signlanguage_ai/services/api_service.dart';

class _FakeCamera implements CameraDevice {
  int starts = 0;
  int stops = 0;
  int closes = 0;
  bool denied = false;
  bool switched = false;
  Completer<void>? opening;
  final clip = PlatformFile(name: 'camera.webm', size: 3, bytes: Uint8List(3));

  @override
  bool get canSwitch => true;
  @override
  Widget get preview => const Text('Camera preview');

  @override
  Future<void> open({
    required bool switchLens,
    required VoidCallback onError,
  }) async {
    if (denied) throw CameraException('CameraAccessDenied', null);
    switched = switchLens;
    await opening?.future;
  }

  @override
  Future<void> start() async {
    starts++;
  }

  @override
  Future<PlatformFile> stop() async {
    stops++;
    return clip;
  }

  @override
  Future<void> close() async {
    closes++;
  }
}

void main() {
  late _FakeCamera camera;
  late int requests;
  PlatformFile? returned;

  setUp(() {
    camera = _FakeCamera();
    requests = 0;
    returned = null;
  });

  Future<void> showCamera(
    WidgetTester tester, {
    bool live = true,
    Future<String> Function()? respond,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                returned = await Navigator.of(context).push<PlatformFile>(
                  MaterialPageRoute<PlatformFile>(
                    builder: (_) => CameraScreen(
                      device: camera,
                      live: live,
                      onWindow: (clip) async {
                        expect(clip, same(camera.clip));
                        requests++;
                        return respond == null
                            ? 'Prediction $requests'
                            : await respond();
                      },
                    ),
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
  }

  test('camera names use the browser MIME type or a native extension', () {
    expect(
      cameraFileName(
        XFile('blob:123', mimeType: 'video/webm;codecs="vp9,opus"'),
      ),
      'camera.webm',
    );
    expect(
      cameraFileName(XFile('blob:456', mimeType: 'video/mp4')),
      'camera.mp4',
    );
    expect(
      cameraFileName(XFile('some/path/temporary.MOV', name: 'temporary.MOV')),
      'camera.mov',
    );
    expect(
      () => cameraFileName(XFile('blob:789')),
      throwsA(isA<CameraException>()),
    );
  });

  for (final automatic in [true, false]) {
    testWidgets(
      'manual capture returns a clip for review (automatic stop $automatic)',
      (tester) async {
        await showCamera(tester, live: false);
        await tap(tester, 'Record');
        await tester.pump(const Duration(seconds: 9));
        expect(camera.stops, 0);
        if (automatic) {
          await tester.pump(const Duration(seconds: 1));
        } else {
          await tap(tester, 'Stop and review');
        }
        await tester.pumpAndSettle();
        expect(returned, same(camera.clip));
        expect(requests, 0);
        expect(camera.stops, 1);
        expect(camera.closes, 1);
      },
    );
  }

  testWidgets('live windows wait for the previous response and show timing', (
    tester,
  ) async {
    final pending = Completer<String>();
    await showCamera(
      tester,
      respond: () async => requests == 1 ? pending.future : 'Second',
    );
    await tap(tester, 'Start live');
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 6));
    expect(requests, 1);
    expect(camera.starts, 1);
    pending.complete('First');
    // Flush the completed request, then draw the frame it scheduled.
    await tester.pump();
    await tester.pump();
    expect(find.text('First'), findsOneWidget);
    expect(find.textContaining('Clip 1 · Server round trip'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Second'), findsOneWidget);
    await tap(tester, 'Stop live');
    await tester.pump(const Duration(seconds: 3));
    expect(requests, 2);
    expect(camera.stops, 3);
    expect(camera.closes, 1);
  });

  testWidgets(
    '422 allows a retry but another server failure stops the camera',
    (tester) async {
      await showCamera(
        tester,
        respond: () async {
          if (requests == 1) {
            throw const ApiException('No hands', statusCode: 422);
          }
          throw const ApiException('Server unavailable', statusCode: 502);
        },
      );
      await tap(tester, 'Start live');
      await tester.pump(const Duration(seconds: 2));
      expect(find.textContaining('Try signing again'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Server unavailable'), findsOneWidget);
      expect(camera.starts, 2);
      expect(camera.closes, 1);
    },
  );

  testWidgets('stop releases the camera and ignores a late prediction', (
    tester,
  ) async {
    final pending = Completer<String>();
    await showCamera(tester, respond: () => pending.future);
    await tap(tester, 'Start live');
    await tester.pump(const Duration(seconds: 2));
    await tap(tester, 'Stop live');
    expect(camera.closes, 1);
    pending.complete('Late');
    await tester.pump();
    expect(find.text('Late'), findsNothing);
    expect(find.text('Camera off'), findsOneWidget);
    expect(camera.starts, 1);
  });

  testWidgets('hidden app discards a partial clip and stays off on resume', (
    tester,
  ) async {
    await showCamera(tester);
    await tap(tester, 'Start live');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 3));
    expect(camera.stops, 1);
    expect(camera.closes, 1);
    expect(requests, 0);
    expect(find.text('Camera off'), findsOneWidget);
  });

  testWidgets('logout disposes an active recording without sending it', (
    tester,
  ) async {
    await showCamera(tester);
    await tap(tester, 'Start live');
    // Logout removes the entire authenticated navigator, including this route.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    expect(camera.stops, 1);
    expect(camera.closes, 1);
    expect(requests, 0);
  });

  testWidgets(
    'permission denial can be retried and lens switching closes the previous camera',
    (tester) async {
      camera.denied = true;
      await showCamera(tester);
      expect(find.textContaining('Allow camera access'), findsOneWidget);
      camera.denied = false;
      await tap(tester, 'Reopen camera');
      await tester.tap(find.byTooltip('Switch camera'));
      await tester.pump();
      expect(camera.switched, isTrue);
      expect(camera.closes, 2);
      expect(find.text('Camera preview'), findsOneWidget);
    },
  );

  testWidgets(
    'removing the route while permission is pending closes the late camera',
    (tester) async {
      camera.opening = Completer<void>();
      await showCamera(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      camera.opening!.complete();
      await tester.pump();
      expect(camera.closes, 1);
      expect(camera.starts, 0);
      expect(requests, 0);
    },
  );
}
