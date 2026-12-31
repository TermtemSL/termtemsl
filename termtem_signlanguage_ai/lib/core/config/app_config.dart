import 'package:flutter/foundation.dart';

class AppConfig {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  static const googleEnabled = bool.fromEnvironment('ENABLE_GOOGLE_LOGIN');
  static const authRedirect = String.fromEnvironment(
    'AUTH_REDIRECT_URL',
    defaultValue: 'io.termtemsl.app://login-callback/',
  );

  static String get authRedirectUrl => kIsWeb ? Uri.base.origin : authRedirect;

  // Only accept PKCE callbacks on our own route. The SDK's default detector
  // also accepts links containing raw session tokens in the URL fragment.
  static bool isAuthCallback(Uri uri) {
    final expected = Uri.parse(authRedirectUrl);
    if (uri.scheme != expected.scheme ||
        uri.authority != expected.authority ||
        uri.userInfo.isNotEmpty ||
        uri.path != (expected.path.isEmpty ? '/' : expected.path)) {
      return false;
    }
    final Map<String, List<String>> parameters;
    final Map<String, String> fragment;
    try {
      parameters = uri.queryParametersAll;
      fragment = Uri.splitQueryString(uri.fragment);
    } on FormatException {
      return false;
    }
    for (final key in ['access_token', 'refresh_token']) {
      if (parameters.containsKey(key) || fragment.containsKey(key)) return false;
    }
    final codes = parameters['code'];
    if (codes != null) {
      return codes.length == 1 && codes.single.isNotEmpty;
    }
    // Failed email links may carry the error in the fragment.
    return const ['error', 'error_code', 'error_description'].any(
      (key) => parameters.containsKey(key) || fragment.containsKey(key),
    );
  }

  static String get apiBaseUrl {
    const configured = String.fromEnvironment('API_BASE_URL');
    if (configured.isNotEmpty) return configured.replaceAll(RegExp(r'/+$'), '');
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? 'http://10.0.2.2:8080'
        : 'http://127.0.0.1:8080';
  }
}
