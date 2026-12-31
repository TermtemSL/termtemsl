import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:termtem_signlanguage_ai/features/admin/admin_screen.dart';
import 'package:termtem_signlanguage_ai/features/education/education_screen.dart';
import 'package:termtem_signlanguage_ai/features/translate/history_screen.dart';
import 'package:termtem_signlanguage_ai/features/translate/translate_screen.dart';
import 'package:termtem_signlanguage_ai/services/api_service.dart';

const id = 'ee959628-277f-4f31-b48f-dff898cf5ac6';

ApiService apiWith(Future<http.Response> Function(http.Request) reply) {
  final api = ApiService(
    tokenProvider: () async => 'test-token',
    client: MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer test-token');
      expect(request.followRedirects, isFalse);
      return reply(request);
    }),
  );
  addTearDown(api.close);
  return api;
}

void main() {
  test('live clips never request storage, camera clips can opt in, Thai labels survive', () async {
    var live = true;
    final api = apiWith((request) async {
      expect(
        request.body,
        contains(live ? '\r\n\r\nlive\r\n' : '\r\n\r\ncamera\r\n'),
      );
      expect(request.body, contains('name="save_history"\r\n\r\n${!live}\r\n'));
      return http.Response.bytes(
        utf8.encode(
          '{"success":true,"data":{"prediction":{"label":"ขอโทษ","mode":"model","confidence":0.65}}}',
        ),
        200,
      );
    });
    final file = PlatformFile(
      name: 'camera.webm',
      size: 3,
      bytes: Uint8List(3),
    );
    final result = await api.uploadSelectedVideo(
      file,
      source: 'live',
      saveHistory: true,
    );
    expect(result['data']['prediction']['label'], 'ขอโทษ');
    live = false;
    await api.uploadSelectedVideo(file, source: 'camera', saveHistory: true);
  });
  test('rejects insecure remote origin before getting credentials', () async {
    final api = ApiService(
      baseUrl: 'http://unsafe.example',
      tokenProvider: () async => fail('read token'),
    );
    addTearDown(api.close);
    await expectLater(api.history(), throwsA(isA<ApiException>()));
  });
  testWidgets('translate starts with no consent and offers both camera modes', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: TranslateScreen())),
    );
    expect(find.text('Record clip'), findsOneWidget);
    expect(find.text('Live translation'), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
  });
  testWidgets('history requires confirmation and reloads after removal', (
    tester,
  ) async {
    var deleted = false;
    final api = apiWith((r) async {
      if (r.method == 'DELETE') {
        expect(r.url.path, '/api/history/$id');
        deleted = true;
        return http.Response('', 204);
      }
      expect(r.url.path, '/api/history');
      return http.Response(
        deleted
            ? '{"data":[]}'
            : '{"data":[{"id":"$id","source":"camera","label":"Hello","confidence":0.85,"created_at":"2026-01-01T00:00:00Z"}]}',
        200,
      );
    });
    await tester.pumpWidget(MaterialApp(home: HistoryScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsOneWidget);
    await tester.tap(find.byTooltip('Delete translation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(deleted, isFalse);
    await tester.tap(find.byTooltip('Delete translation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(deleted, isTrue);
    expect(find.text('No saved translations yet.'), findsOneWidget);
  });
  testWidgets('older results stay accessible without mixing pages', (
    tester,
  ) async {
    final api = apiWith((r) async {
      final offset = r.url.queryParameters['offset'];
      expect(['0', '50'], contains(offset));
      return http.Response(
        jsonEncode({
          'data': List.generate(
            offset == '0' ? 50 : 1,
            (index) => {
              'id': id,
              'source': 'upload',
              'label': offset == '0' ? 'New $index' : 'Old result',
              'confidence': 0.9,
            },
          ),
        }),
        200,
      );
    });
    await tester.pumpWidget(MaterialApp(home: HistoryScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Older results'));
    await tester.pumpAndSettle();
    expect(find.text('Old result'), findsOneWidget);
    await tester.tap(find.byTooltip('Newer results'));
    await tester.pumpAndSettle();
    expect(find.text('New 0'), findsOneWidget);
  });
  testWidgets('practice saves one step and renders the server count', (
    tester,
  ) async {
    var done = 1;
    final api = apiWith((r) async {
      if (r.method == 'POST') {
        expect(r.url.path, '/api/lessons/greetings/progress');
        expect(jsonDecode(r.body), {'expected_steps': 1});
        done++;
        return http.Response('{"steps_done":$done}', 200);
      }
      expect(r.url.path, '/api/lessons');
      return http.Response(
        '{"data":[{"id":"greetings","title":"Essential Greetings","category":"Basics","total_steps":5,"steps_done":$done}]}',
        200,
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: EducationScreen(api: api)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1/5 steps'), findsOneWidget);
    await tester.tap(find.text('Essential Greetings'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining("Let's go"));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Done practicing'));
    await tester.pumpAndSettle();
    expect(done, 2);
    expect(find.text('2/5 steps'), findsOneWidget);
  });
  testWidgets('directory hides internal details on denial', (tester) async {
    final api = apiWith((r) async {
      expect(r.url.path, '/api/admin/users');
      expect(r.url.queryParameters['offset'], '0');
      return http.Response('sensitive', 403);
    });
    await tester.pumpWidget(MaterialApp(home: AdminScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Access denied.'), findsOneWidget);
    expect(find.text('sensitive'), findsNothing);
  });
}
