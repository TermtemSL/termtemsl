import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:termtem_signlanguage_ai/core/config/app_config.dart';
import 'package:termtem_signlanguage_ai/screens/auth_feedback.dart';
import 'package:termtem_signlanguage_ai/services/auth_service.dart';

import 'auth_service_test.dart' show testToken;

class _VerifierStore extends GotrueAsyncStorage {
  final values = <String, String>{};

  @override
  Future<String?> getItem({required String key}) async => values[key];
  @override
  Future<void> setItem({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async => values.remove(key);
}

class _LoginStore extends AppSessionStorage {
  _LoginStore() : super('https://example.supabase.co');

  final saved = <String>[];
  int removals = 0;
  @override
  Future<void> saveLogin(Session session) async => saved.add(session.user.id);
  @override
  Future<void> removePersistedSession() async => removals++;
}

Map<String, Object> _session(String id) => {
  'access_token': testToken(id == 'member' ? 3600 : 7200),
  'refresh_token': 'fake-refresh',
  'token_type': 'bearer',
  'expires_in': 3600,
  'user': {
    'id': id,
    'aud': 'authenticated',
    'email': 'member@example.com',
    'created_at': '2026-01-01T00:00:00Z',
    'app_metadata': {},
    'user_metadata': {},
  },
};

void main() {
  final callback = Uri.parse('${AppConfig.authRedirect}?code=test-code');
  late SupabaseClient client;
  late _LoginStore storage;
  late AuthService auth;
  late List<http.Request> requests;
  String? failure;
  bool failLogout = false;
  bool missingSession = false;

  setUp(() {
    requests = [];
    failure = null;
    failLogout = false;
    missingSession = false;
    storage = _LoginStore();
    client = SupabaseClient(
      'https://example.supabase.co',
      'public-test-key',
      authOptions: AuthClientOptions(
        autoRefreshToken: false,
        pkceAsyncStorage: _VerifierStore(),
      ),
      httpClient: MockClient((request) async {
        requests.add(request);
        if (failure != null) {
          return http.Response(
            jsonEncode({'error_code': failure, 'msg': 'sensitive detail'}),
            400,
          );
        }
        return switch (request.url.path) {
          '/auth/v1/recover' => http.Response('{}', 200),
          '/auth/v1/verify' => http.Response(
            missingSession ? '{}' : jsonEncode(_session('member')),
            200,
          ),
          '/auth/v1/token' => http.Response(
            jsonEncode(_session('member')),
            200,
          ),
          '/auth/v1/user' => http.Response(
            jsonEncode(_session('member')['user']),
            200,
          ),
          '/auth/v1/logout' => http.Response('', failLogout ? 500 : 204),
          _ => throw StateError('Unexpected request'),
        };
      }),
    );
    auth = AuthService(client, storage: storage);
  });

  tearDown(() async {
    auth.dispose();
    await client.dispose();
  });

  // Use the installed SDK for recovery. Only HTTP and local storage are mocked.
  Future<void> recover() async {
    await auth.requestPasswordReset(' member@example.com ');
    await auth.verifyPasswordResetCode(' member@example.com ', ' 012345 ');
    await pumpEventQueue();
    expect(auth.isRecovering, isTrue);
    expect(auth.isSignedIn, isFalse);
    await expectLater(auth.accessToken(), throwsA(isA<AuthException>()));
  }

  test('only the exact app callback with a code or an error is handled', () {
    expect(AppConfig.isAuthCallback(callback), isTrue);
    expect(
      AppConfig.isAuthCallback(
        Uri.parse('${AppConfig.authRedirect}#error=access_denied'),
      ),
      isTrue,
    );
    for (final uri in [
      callback.replace(scheme: 'other'),
      callback.replace(host: 'other'),
      callback.replace(path: '/other'),
      callback.replace(query: 'code='),
      callback.replace(query: 'code=a&code=b'),
      Uri.parse('${AppConfig.authRedirect}#access_token=fake&type=recovery'),
    ]) {
      expect(AppConfig.isAuthCallback(uri), isFalse);
    }
  });

  test('email OTP recovery is isolated, updates the password and signs out globally', () async {
    final loggedInDuringReset = <bool>[];
    auth.addListener(() => loggedInDuringReset.add(auth.isSignedIn));
    await recover();
    final request = requests.first;
    expect(request.url.path, '/auth/v1/recover');
    expect(request.url.queryParameters.containsKey('redirect_to'), isFalse);
    final body = jsonDecode(request.body);
    expect(body['email'], 'member@example.com');
    final verify = requests[1];
    expect(verify.url.path, '/auth/v1/verify');
    expect(verify.method, 'POST');
    final verification = jsonDecode(verify.body);
    expect(verification['type'], 'recovery');
    expect(verification['email'], 'member@example.com');
    expect(verification['token'], '012345');
    expect(verification['redirect_to'], isNull);
    await client.auth.refreshSession();
    await pumpEventQueue();
    expect(auth.isRecovering, isTrue);
    await auth.updatePassword('new passphrase with a space ');
    await pumpEventQueue();
    final update = requests.singleWhere((request) => request.method == 'PUT');
    expect(update.url.path, '/auth/v1/user');
    expect(jsonDecode(update.body), {
      'password': 'new passphrase with a space ',
    });
    expect(requests.last.url.queryParameters['scope'], 'global');
    expect(auth.notice, AuthNotice.passwordChanged);
    expect(auth.isRecovering, isFalse);
    expect(auth.isSignedIn, isFalse);
    expect(loggedInDuringReset, isNot(contains(true)));
    expect(storage.saved, isEmpty);
    expect(storage.removals, greaterThan(0));
    expect(client.auth.currentSession, isNull);
  });

  test(
    'a rejected OTP or a missing session never permits a password update',
    () async {
      failure = 'otp_expired';
      for (final incomplete in [false, true]) {
        missingSession = incomplete;
        if (incomplete) failure = null;
        await expectLater(
          auth.verifyPasswordResetCode('member@example.com', '000000'),
          throwsA(isA<AuthException>()),
        );
        await pumpEventQueue();
        expect(auth.isRecovering, isFalse);
        expect(auth.isSignedIn, isFalse);
        await expectLater(
          auth.updatePassword('a long new passphrase'),
          throwsA(isA<AuthException>()),
        );
      }
      expect(requests.every((r) => r.url.path == '/auth/v1/verify'), isTrue);
      expect(storage.saved, isEmpty);
    },
  );

  test(
    'a code can be verified after restarting without sending a new email',
    () async {
      await auth.verifyPasswordResetCode('member@example.com', '00001234');
      await pumpEventQueue();
      expect(requests.single.url.path, '/auth/v1/verify');
      expect(auth.isRecovering, isTrue);
      expect(auth.isSignedIn, isFalse);
    },
  );

  test(
    'a normal session is saved but cannot update a recovery password',
    () async {
      await client.auth.setInitialSession(jsonEncode(_session('member')));
      await pumpEventQueue();
      expect(auth.isSignedIn, isTrue);
      expect(storage.saved, ['member']);
      await expectLater(
        auth.updatePassword('password123'),
        throwsA(isA<AuthException>()),
      );
      expect(requests, isEmpty);
    },
  );

  test(
    'a refresh cannot initiate login or replace the recovery identity',
    () async {
      await client.auth.recoverSession(jsonEncode(_session('other')));
      await pumpEventQueue();
      expect(auth.isSignedIn, isFalse);
      await recover();
      await client.auth.recoverSession(jsonEncode(_session('other')));
      await pumpEventQueue();
      expect(auth.isSignedIn, isFalse);
      expect(auth.isRecovering, isFalse);
      expect(auth.notice, AuthNotice.recoveryExpired);
      await expectLater(
        auth.updatePassword('password123'),
        throwsA(isA<AuthException>()),
      );
      expect(requests.where((request) => request.method == 'PUT'), isEmpty);
      expect(storage.saved, isEmpty);
    },
  );

  test(
    'update failures keep recovery isolated and cancellation signs out locally',
    () async {
      await recover();
      failure = 'same_password';
      await expectLater(
        auth.updatePassword('password123'),
        throwsA(isA<AuthException>()),
      );
      expect(auth.isRecovering, isTrue);
      expect(auth.isSignedIn, isFalse);
      failure = null;
      await auth.signOut();
      await pumpEventQueue();
      expect(auth.isRecovering, isFalse);
      expect(auth.isSignedIn, isFalse);
      expect(requests.last.url.queryParameters['scope'], 'local');
    },
  );

  test(
    'logout failure after update does not report a failed password change',
    () async {
      await recover();
      failLogout = true;
      await auth.updatePassword('a long new passphrase');
      await pumpEventQueue();
      expect(auth.isSignedIn, isFalse);
      expect(auth.isRecovering, isFalse);
      expect(auth.notice, AuthNotice.signOutIncomplete);
    },
  );

  test(
    'address-specific errors are neutral and global rate limits actionable',
    () async {
      for (failure in [
        'user_not_found',
        'user_banned',
        'email_address_not_authorized',
        'over_email_send_rate_limit',
      ]) {
        await auth.requestPasswordReset('member@example.com');
      }
      failure = 'user_already_exists';
      expect(
        await auth.signUp('Member', 'member@example.com', 'password123'),
        isFalse,
      );
      failure = 'over_request_rate_limit';
      await expectLater(
        auth.requestPasswordReset('member@example.com'),
        throwsA(isA<AuthException>()),
      );
      expect(auth.isSignedIn, isFalse);
    },
  );

  test(
    'feedback gives safe next steps and never exposes raw server details',
    () {
      for (final entry in {
        'invalid_credentials': 'email or password',
        'email_not_confirmed': 'Confirm your email',
        'weak_password': 'stronger password',
        'same_password': 'different',
        'over_request_rate_limit': 'Wait',
        'otp_expired': 'new code',
        'unknown': 'try again',
      }.entries) {
        final feedback = AuthFeedback.forError(
          AuthException('sensitive detail', code: entry.key),
        );
        expect(feedback.text, contains(entry.value));
        expect(feedback.text, isNot(contains('sensitive detail')));
      }
    },
  );
}
