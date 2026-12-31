import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/auth_service.dart';

class AuthFeedback {
  const AuthFeedback.info(this.text) : isError = false;
  const AuthFeedback.error(this.text) : isError = true;

  final String text;
  final bool isError;

  static const invalidLink = AuthFeedback.error(
    'This link is invalid or expired. For a password reset, use Forgot password? to request a code.',
  );
  static const invalidCode = AuthFeedback.error(
    'This code is incorrect or expired. Check the email address and latest code, or request a new code.',
  );
  static const recoveryExpired = AuthFeedback.error(
    'Your password reset session ended. Use Forgot password? to request a new code.',
  );

  static AuthFeedback? forNotice(AuthNotice? notice) => switch (notice) {
    AuthNotice.invalidLink => invalidLink,
    AuthNotice.recoveryExpired => recoveryExpired,
    AuthNotice.linkOffline => const AuthFeedback.error(
      'Couldn’t open the link. Check your connection, then open it again.',
    ),
    AuthNotice.passwordChanged => const AuthFeedback.info(
      'Password updated. Sign in with your new password.',
    ),
    AuthNotice.signOutIncomplete => const AuthFeedback.error(
      'Password updated. We couldn’t confirm sign-out on all devices.',
    ),
    null => null,
  };

  // Never show raw service errors, which can include request details.
  static AuthFeedback forError(Object error, {bool verifyingCode = false}) {
    if (error is! AuthException || error is AuthRetryableFetchException) {
      return const AuthFeedback.error(
        'Couldn’t reach the sign-in service. Check your connection and try again.',
      );
    }
    if (error.statusCode == '429' ||
        error.code == 'over_request_rate_limit' ||
        error.code == 'over_email_send_rate_limit') {
      return const AuthFeedback.error(
        'Too many requests. Wait a few minutes before trying again.',
      );
    }
    // Don't disclose whether the address or the code failed verification.
    if (verifyingCode &&
        (error.statusCode == '400' ||
            error.statusCode == '403' ||
            error.code == 'user_not_found' ||
            error.code == 'invalid_credentials')) {
      return invalidCode;
    }
    return switch (error.code ?? error.message) {
      'invalid_credentials' ||
      'Invalid login credentials' ||
      'user_not_found' ||
      'user_banned' => const AuthFeedback.error(
        'The email or password is incorrect. Try again or reset your password.',
      ),
      'email_not_confirmed' ||
      'Email not confirmed' => const AuthFeedback.error(
        'Confirm your email before signing in. Check your inbox and spam folder.',
      ),
      'email_address_invalid' => const AuthFeedback.error(
        'Check the spelling of your email address.',
      ),
      'same_password' => const AuthFeedback.error(
        'Choose a password different from your current one.',
      ),
      'weak_password' => const AuthFeedback.error(
        'Choose a stronger password. Try a longer, unique passphrase.',
      ),
      'signup_disabled' => const AuthFeedback.error(
        'New accounts are currently disabled. Please contact support.',
      ),
      'email_address_not_authorized' ||
      'email_provider_disabled' => const AuthFeedback.error(
        'Email delivery is unavailable. Please contact support.',
      ),
      'otp_expired' => invalidCode,
      'session_expired' ||
      'session_not_found' ||
      'bad_jwt' ||
      'reauthentication_needed' => recoveryExpired,
      _ => const AuthFeedback.error(
        'We couldn’t complete that request. Please try again.',
      ),
    };
  }
}
