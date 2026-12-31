import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:termtem_signlanguage_ai/features/translate/camera/camera_screen.dart';
import 'package:termtem_signlanguage_ai/main.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'widget_test.dart' show FakeAuth;

// Exercise the real preview controller without needing a platform decoder.
class _PreviewPlatform extends VideoPlayerPlatform {
  bool playing = false;
  bool disposed = false;

  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(VideoCreationOptions options) async => 1;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final events = StreamController<VideoEvent>(onCancel: () async {});
    addTearDown(events.close);
    events.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 5),
        size: const Size(320, 240),
      ),
    );
    return events.stream;
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Future<void> play(int playerId) async => playing = true;
  @override
  Future<void> pause(int playerId) async => playing = false;
  @override
  Future<void> dispose(int playerId) async => disposed = true;
}

Future<void> tap(WidgetTester tester, String label) async {
  final button = find.text(label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  late FakeAuth auth;
  setUp(() {
    auth = FakeAuth()..signedIn = true;
    addTearDown(auth.dispose);
  });

  testWidgets(
    'a pending translation finishes offscreen and survives tab changes',
    (tester) async {
      final response = Completer<http.Response>();
      var uploads = 0;
      final original = VideoPlayerPlatform.instance;
      final preview = _PreviewPlatform();
      VideoPlayerPlatform.instance = preview;
      addTearDown(() => VideoPlayerPlatform.instance = original);
      await http.runWithClient(
        () async {
          await tester.pumpWidget(MyApp(auth: auth));
          await tester.pumpAndSettle();
          await tap(tester, 'Translate');

          // Return a recording from the camera route without using real hardware.
          await tester.tap(find.text('Record clip'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          Navigator.of(tester.element(find.byType(CameraScreen))).pop(
            PlatformFile(
              name: 'clip.mp4',
              path: '/clip.mp4',
              size: 3,
              bytes: Uint8List(3),
            ),
          );
          await tester.pumpAndSettle();
          final play = find.byIcon(Icons.play_circle_fill);
          await tester.ensureVisible(play);
          await tester.tap(play);
          await tester.pump();
          expect(preview.playing, isTrue);
          await tap(tester, 'Start Translation');
          expect(uploads, 1);
          expect(find.text('Processing video...'), findsOneWidget);
          await tap(tester, 'Home');
          expect(preview.playing, isFalse);
          expect(preview.disposed, isFalse);
          response.complete(
            http.Response.bytes(
              utf8.encode(
                '{"success":true,"history_status":"skipped","data":{"prediction":'
                '{"label":"สวัสดี","confidence":0.93,"mode":"model"}}}',
              ),
              200,
            ),
          );
          await tester.pumpAndSettle();
          await tap(tester, 'Translate Video');
          expect(play, findsOneWidget);
          expect(find.text('สวัสดี'), findsOneWidget);
          expect(find.text('93%'), findsOneWidget);
          expect(find.text('MODE: model'), findsOneWidget);
          expect(find.text('Change Video'), findsOneWidget);

          await tap(tester, 'Chat');
          await tap(tester, 'Translate');
          expect(find.text('สวัสดี'), findsOneWidget);
          expect(uploads, 1);
          await tester.ensureVisible(find.byIcon(Icons.close));
          await tester.pumpAndSettle();
          await tester.tap(find.byIcon(Icons.close));
          await tester.pumpAndSettle();
          expect(find.text('Upload Video'), findsOneWidget);
          expect(preview.disposed, isTrue);
          await tap(tester, 'Home');
          await tap(tester, 'Translate');
          expect(find.text('No translation yet'), findsOneWidget);
          expect(find.text('Upload Video'), findsOneWidget);
        },
        () => MockClient((request) async {
          if (request.url.path == '/api/lessons') {
            return http.Response('{"data":[]}', 200);
          }
          expect(request.url.path, '/api/videos/process');
          expect(request.body, contains('name="save_history"\r\n\r\nfalse'));
          uploads++;
          return response.future;
        }),
      );
    },
  );

  testWidgets('tab state belongs only to the current signed-in session', (
    tester,
  ) async {
    await tester.pumpWidget(MyApp(auth: auth));
    await tester.pumpAndSettle();
    await tap(tester, 'Translate');
    await tap(tester, 'Save predictions to history');
    await tap(tester, 'Chat');
    await tester.enterText(
      find.byType(TextField).hitTestable(),
      'draft message',
    );
    await tap(tester, 'Education');
    await tester.enterText(find.byType(TextField), 'greetings');
    await tap(tester, 'Chat');
    expect(find.text('draft message'), findsOneWidget);
    await tap(tester, 'Education');
    expect(find.text('greetings'), findsOneWidget);
    await tap(tester, 'Translate');
    bool savesHistory() =>
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value;
    expect(savesHistory(), isTrue);

    await auth.signOut();
    await tester.pumpAndSettle();
    await auth.signIn('member@example.com', 'password123');
    await tester.pumpAndSettle();
    await tap(tester, 'Translate');
    expect(savesHistory(), isFalse);
    await tap(tester, 'Chat');
    expect(find.text('draft message'), findsNothing);
  });

  testWidgets('Home and Education refresh progress when revisited', (
    tester,
  ) async {
    var reads = 0;
    var completed = 1;
    final save = Completer<http.Response>();
    await http.runWithClient(
      () async {
        await tester.pumpWidget(MyApp(auth: auth));
        await tester.pumpAndSettle();
        expect(find.text('1 of 5 practice steps'), findsOneWidget);
        expect(reads, 1, reason: 'Education should load only on first visit');

        await tap(tester, 'Education');
        expect(find.text('1/5 steps'), findsOneWidget);
        await tap(tester, 'Essential Greetings');
        await tester.tap(find.textContaining("Let's go"));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Done practicing'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Home's first read can beat the pending progress update.
        await tap(tester, 'Home');
        expect(find.text('1 of 5 practice steps'), findsOneWidget);
        completed = 2;
        save.complete(http.Response('{"steps_done":2}', 200));
        await tester.pumpAndSettle();
        expect(find.text('2 of 5 practice steps'), findsOneWidget);
        completed = 3;
        await tap(tester, 'Education');
        expect(find.text('3/5 steps'), findsOneWidget);
        await tap(tester, 'Home');
        expect(find.text('3 of 5 practice steps'), findsOneWidget);
      },
      () => MockClient((request) async {
        if (request.method == 'POST') {
          expect(request.url.path, '/api/lessons/greetings/progress');
          return save.future;
        }
        expect(request.url.path, '/api/lessons');
        reads++;
        return http.Response(
          '{"data":[{"id":"greetings","title":"Essential Greetings",'
          '"category":"Basics","total_steps":5,"steps_done":$completed}]}',
          200,
        );
      }),
    );
  });
}
