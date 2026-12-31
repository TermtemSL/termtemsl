import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:termtem_signlanguage_ai/features/translate/camera/camera_device.dart';
import 'package:termtem_signlanguage_ai/features/translate/camera/camera_screen.dart';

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
  PlatformFile? returned;

  setUp(() {
    camera = _FakeCamera();
    returned = null;
  });

  Future<void> showCamera(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                returned = await Navigator.of(context).push<PlatformFile>(
                  MaterialPageRoute<PlatformFile>(
                    builder: (_) => CameraScreen(device: camera),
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
        await showCamera(tester);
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
        expect(camera.stops, 1);
        expect(camera.closes, 1);
      },
    );
  }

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
    },
  );
}
