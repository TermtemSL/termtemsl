import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config/app_config.dart';

enum AuthNotice {
  invalidLink,
  linkOffline,
  recoveryExpired,
  passwordChanged,
  signOutIncomplete,
}

abstract class AuthController extends ChangeNotifier {
  User? get user;
  bool get isSignedIn;
  DateTime? get recoveryDeadline;
  bool get isRecovering => recoveryDeadline != null;
  AuthNotice? notice;

  Future<void> signIn(String email, String password);
  Future<bool> signUp(String name, String email, String password);
  Future<void> requestPasswordReset(String email);
  Future<void> verifyPasswordResetCode(String email, String code);
  Future<void> updatePassword(String password);
  Future<void> signInWithGoogle();
  Future<String> accessToken();
  Future<void> signOut();
}

// Keep the SDK's storage key and restoration behavior for existing users.
// Its automatic writer receives only JSON, so it can't tell a recovery
// session from a login. AuthService writes after checking the event instead.
class AppSessionStorage extends SharedPreferencesLocalStorage {
  AppSessionStorage(String url)
    : super(
        persistSessionKey:
            'sb-${Uri.parse(url).host.split('.').first}-auth-token',
      );

  // On web, Supabase performs a second restore after processing the URL.
  // Never let a previous login replace a freshly exchanged sign-in code.
  final _openingLink = kIsWeb && AppConfig.isAuthCallback(Uri.base);

  @override
  Future<bool> hasAccessToken() =>
      _openingLink ? Future.value(false) : super.hasAccessToken();

  @override
  Future<void> persistSession(String persistSessionString) async {}

  Future<void> saveLogin(Session session) =>
      super.persistSession(jsonEncode(session.toJson()));
}

class AuthService extends AuthController {
  AuthService(this.client, {this._storage}) {
    _subscription = client.auth.onAuthStateChange.listen(
      _onAuthState,
      onError: (Object error) {
        // A failed link should be actionable. A transient refresh failure
        // must not erase a signed-in user's persisted session.
        if (client.auth.currentSession == null && error is AuthException) {
          notice = error is AuthRetryableFetchException
              ? AuthNotice.linkOffline
              : AuthNotice.invalidLink;
          notifyListeners();
        }
      },
    );
  }

  final SupabaseClient client;
  final AppSessionStorage? _storage;
  late final StreamSubscription<AuthState> _subscription;
  Session? _session;
  DateTime? _recoveryDeadline;
  Timer? _recoveryTimer;
  static const _recoveryLifetime = Duration(minutes: 15);

  void _onAuthState(AuthState state) {
    final next = state.session;
    if (next == null || state.event == AuthChangeEvent.signedOut) {
      _endRecovery();
      _session = null;
    } else if (state.event == AuthChangeEvent.passwordRecovery) {
      _endRecovery();
      _session = next;
      notice = null;
      _recoveryDeadline = DateTime.now().add(_recoveryLifetime);
      _recoveryTimer = Timer(_recoveryLifetime, _expireRecovery);
    } else if (state.event == AuthChangeEvent.signedIn ||
        state.event == AuthChangeEvent.initialSession) {
      _endRecovery();
      _session = next;
      notice = null;
    } else if (_session?.user.id == next.user.id) {
      // A refresh or profile update can maintain an established session,
      // but cannot open the app or switch the account being recovered.
      _session = next;
    } else {
      if (isRecovering) notice = AuthNotice.recoveryExpired;
      _endRecovery();
      _session = null;
    }
    unawaited(_storeLogin());
    notifyListeners();
  }

  void _endRecovery() {
    _recoveryDeadline = null;
    _recoveryTimer?.cancel();
  }

  Future<void> _storeLogin() async {
    final storage = _storage;
    if (storage == null) return;
    try {
      if (isRecovering) {
        await storage.removePersistedSession();
      } else if (isSignedIn) {
        await storage.saveLogin(_session!);
      }
    } catch (_) {
      // Keep the session in memory if device storage is unavailable.
    }
  }

  @override
  User? get user => _session?.user;

  @override
  bool get isSignedIn => !isRecovering && _session != null;

  @override
  DateTime? get recoveryDeadline => _recoveryDeadline;

  @override
  Future<void> signIn(String email, String password) async {
    final result = await client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
    // The SDK delivers signedIn asynchronously. An explicit password login
    // must already be usable by the caller when this future completes.
    if (identical(result.session, client.auth.currentSession)) {
      _session = result.session;
    }
  }

  @override
  Future<bool> signUp(String name, String email, String password) async {
    try {
      final result = await client.auth.signUp(
        email: email.trim(),
        password: password,
        data: {'full_name': name.trim()},
      );
      return result.session != null;
    } on AuthException catch (error) {
      if (error.code == 'user_already_exists' || error.code == 'email_exists') {
        return false;
      }
      rethrow;
    }
  }

  @override
  Future<void> requestPasswordReset(String email) async {
    try {
      // The Reset Password template sends {{ .Token }} for in-app entry.
      await client.auth.resetPasswordForEmail(email.trim());
    } on AuthException catch (error) {
      // Give the same response regardless of account existence.
      if (const {
        'user_not_found',
        'user_banned',
        'email_address_not_authorized',
        'over_email_send_rate_limit',
      }.contains(error.code)) {
        return;
      }
      rethrow;
    }
  }

  @override
  Future<void> verifyPasswordResetCode(String email, String code) async {
    // Recovery verification emits passwordRecovery. A regular email OTP
    // would sign the user in and bypass the new-password screen.
    final result = await client.auth.verifyOTP(
      email: email.trim(),
      token: code.trim(),
      type: OtpType.recovery,
    );
    if (result.session == null) {
      throw const AuthException('No recovery session', code: 'otp_expired');
    }
  }

  Future<void> _expireRecovery() async {
    if (!isRecovering ||
        _session?.accessToken != client.auth.currentSession?.accessToken) {
      return;
    }
    notice = AuthNotice.recoveryExpired;
    try {
      await signOut();
    } catch (_) {
      // The SDK removes its local session before making the logout request.
    }
  }

  @override
  Future<void> updatePassword(String password) async {
    final session = _session;
    final deadline = recoveryDeadline;
    // iOS can suspend timers in the background. Check the time again here.
    if (deadline == null ||
        !DateTime.now().isBefore(deadline) ||
        session == null ||
        session.isExpired ||
        session.accessToken != client.auth.currentSession?.accessToken) {
      await _expireRecovery();
      throw const AuthException('Recovery required', code: 'session_expired');
    }
    await client.auth.updateUser(UserAttributes(password: password));
    if (deadline != recoveryDeadline ||
        client.auth.currentUser?.id != session.user.id) {
      return;
    }
    notice = AuthNotice.passwordChanged;
    try {
      await client.auth.signOut(scope: SignOutScope.global);
    } catch (_) {
      // The update already succeeded. Don't ask the user to change it again.
      notice = AuthNotice.signOutIncomplete;
      notifyListeners();
    }
  }

  @override
  Future<void> signInWithGoogle() async {
    final launched = await client.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: AppConfig.authRedirectUrl,
    );
    if (!launched) throw const AuthException('Could not open Google sign-in.');
  }

  @override
  Future<String> accessToken() async {
    final session = _session;
    if (!isSignedIn ||
        session == null ||
        session.accessToken != client.auth.currentSession?.accessToken) {
      throw const AuthException('Please sign in to continue.');
    }
    final current = session.isExpired
        ? (await client.auth.refreshSession()).session
        : session;
    if (!isSignedIn ||
        current == null ||
        current.user.id != session.user.id ||
        current.accessToken != client.auth.currentSession?.accessToken) {
      throw const AuthException('Please sign in again.');
    }
    return current.accessToken;
  }

  @override
  Future<void> signOut() => client.auth.signOut(scope: SignOutScope.local);

  @override
  void dispose() {
    _recoveryTimer?.cancel();
    _subscription.cancel();
    super.dispose();
  }
}
