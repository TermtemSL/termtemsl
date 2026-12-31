import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/config/app_config.dart';
import '../services/auth_scope.dart';
import '../shared/widgets/password_field.dart';
import 'auth_feedback.dart';

enum _Mode { signIn, register, forgot, verifyCode, recovery }

enum _Action { submit, google, cancel, resend }

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.register = false, this.recovery = false});
  final bool register;
  final bool recovery;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  // Apply the single-factor policy to new passwords only. Existing users
  // can still sign in with passwords created under the earlier policy.
  static const _minimumLength = 15;

  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  late _Mode _mode;
  bool _busy = false;
  AuthFeedback? _feedback;
  Timer? _cooldown;
  int _secondsLeft = 0;
  String? _lastRecipient;

  bool get _waitingToResend =>
      _secondsLeft > 0 && _lastRecipient == _email.text.trim().toLowerCase();

  @override
  void initState() {
    super.initState();
    _mode = widget.recovery
        ? _Mode.recovery
        : widget.register
        ? _Mode.register
        : _Mode.signIn;
  }

  @override
  void dispose() {
    _cooldown?.cancel();
    _name.dispose();
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _show(_Mode mode, {AuthFeedback? feedback}) {
    FocusScope.of(context).unfocus();
    AuthScope.of(context).notice = null;
    setState(() {
      _mode = mode;
      _code.clear();
      _password.clear();
      _confirm.clear();
      _feedback = feedback;
    });
  }

  // Prevent accidental resends. Supabase enforces the actual rate limit.
  void _startCooldown() {
    _cooldown?.cancel();
    _lastRecipient = _email.text.trim().toLowerCase();
    _secondsLeft = 60;
    _cooldown = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _secondsLeft = (60 - timer.tick).clamp(0, 60));
      if (_secondsLeft == 0) timer.cancel();
    });
  }

  Future<void> _submit([_Action action = _Action.submit]) async {
    final resend = action == _Action.resend;
    if (_busy || ((_mode == _Mode.forgot || resend) && _waitingToResend)) {
      return;
    }
    if (action == _Action.submit && !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final auth = AuthScope.of(context);
    auth.notice = null;
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      if (action == _Action.cancel) {
        await auth.signOut();
      } else if (action == _Action.google) {
        await auth.signInWithGoogle();
      } else {
        switch (resend ? _Mode.forgot : _mode) {
          case _Mode.signIn:
            await auth.signIn(_email.text, _password.text);
          case _Mode.register:
            final signedIn = await auth.signUp(
              _name.text,
              _email.text,
              _password.text,
            );
            if (!signedIn && mounted) {
              _show(
                _Mode.signIn,
                feedback: const AuthFeedback.info(
                  'Check your inbox for a confirmation link. If you already have an account, sign in or reset your password.',
                ),
              );
            }
          case _Mode.forgot:
            await auth.requestPasswordReset(_email.text.trim());
            if (!mounted) return;
            if (resend) _form.currentState!.reset();
            _startCooldown();
            _show(_Mode.verifyCode);
          case _Mode.verifyCode:
            await auth.verifyPasswordResetCode(_email.text.trim(), _code.text);
          case _Mode.recovery:
            await auth.updatePassword(_password.text);
        }
      }
    } catch (error) {
      if (mounted) {
        _feedback = AuthFeedback.forError(
          error,
          verifyingCode: _mode == _Mode.verifyCode && !resend,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _backToSignIn() {
    if (_busy) return;
    if (_mode == _Mode.recovery) {
      _submit(_Action.cancel);
    } else {
      _show(_Mode.signIn);
    }
  }

  String get _title => switch (_mode) {
    _Mode.register => 'Create account',
    _Mode.forgot => 'Forgot password?',
    _Mode.verifyCode => 'Enter reset code',
    _Mode.recovery => 'New password',
    _ => 'Nong Termtem',
  };

  String get _subtitle => switch (_mode) {
    _Mode.signIn => 'Sign in to translate and practise signs',
    _Mode.register =>
      'Use at least $_minimumLength characters for your password.',
    _Mode.forgot => 'Enter your account email to get a one-time reset code.',
    _Mode.verifyCode =>
      'If an account exists for ${_email.text.trim()}, check your inbox or spam folder for the latest code.',
    _Mode.recovery =>
      'Choose a new password with at least $_minimumLength characters.',
  };

  String get _action => switch (_mode) {
    _Mode.signIn => 'Sign in',
    _Mode.register => 'Create account',
    _Mode.forgot =>
      _waitingToResend ? 'Resend in ${_secondsLeft}s' : 'Send reset code',
    _Mode.verifyCode => 'Verify code',
    _Mode.recovery => 'Update password',
  };

  List<Widget> _fields() {
    if (_mode == _Mode.verifyCode) {
      return [
        TextFormField(
          controller: _code,
          enabled: !_busy,
          autofocus: true,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _submit(),
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(labelText: 'Reset code'),
          style: const TextStyle(fontSize: 22, letterSpacing: 4),
          // Supabase supports 6–10 digits. Keep leading zeroes intact.
          validator: (v) => v == null || v.length < 6 || v.length > 10
              ? 'Enter the full code from your email'
              : null,
        ),
      ];
    }
    final newPassword = _mode == _Mode.register || _mode == _Mode.recovery;
    return [
      if (_mode == _Mode.register) ...[
        TextFormField(
          controller: _name,
          enabled: !_busy,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: 'Full name'),
          validator: (v) =>
              v == null || v.trim().isEmpty ? 'Enter your name' : null,
        ),
        const SizedBox(height: 16),
      ],
      if (_mode != _Mode.recovery)
        TextFormField(
          controller: _email,
          enabled: !_busy,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          autocorrect: false,
          onChanged: _mode == _Mode.forgot && _secondsLeft > 0
              ? (_) => setState(() {})
              : null,
          textInputAction: _mode == _Mode.forgot
              ? TextInputAction.done
              : TextInputAction.next,
          onFieldSubmitted: (_) {
            if (_mode == _Mode.forgot) _submit();
          },
          decoration: const InputDecoration(labelText: 'Email'),
          validator: (v) =>
              v == null ||
                  !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(v.trim())
              ? 'Enter a valid email'
              : null,
        ),
      if (_mode != _Mode.forgot) ...[
        if (_mode != _Mode.recovery) const SizedBox(height: 16),
        PasswordField(
          controller: _password,
          label: _mode == _Mode.recovery ? 'New password' : 'Password',
          enabled: !_busy,
          newPassword: newPassword,
          onSubmitted: newPassword ? null : _submit,
          validator: (v) => v == null || v.isEmpty
              ? 'Enter your password'
              : newPassword && v.runes.length < _minimumLength
              ? 'Use at least $_minimumLength characters'
              : null,
        ),
      ],
      if (newPassword) ...[
        const SizedBox(height: 16),
        PasswordField(
          controller: _confirm,
          label: 'Confirm password',
          enabled: !_busy,
          newPassword: true,
          onSubmitted: _submit,
          validator: (v) => v == null || v.isEmpty
              ? 'Confirm your password'
              : v != _password.text
              ? 'Passwords do not match'
              : null,
        ),
      ],
    ];
  }

  List<Widget> _header() => [
    Icon(
      _mode == _Mode.forgot ||
              _mode == _Mode.verifyCode ||
              _mode == _Mode.recovery
          ? Icons.lock_reset
          : Icons.sign_language,
      size: 56,
      color: Colors.teal,
    ),
    const SizedBox(height: 16),
    Text(
      _title,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900),
    ),
    const SizedBox(height: 8),
    Text(_subtitle, textAlign: TextAlign.center),
    const SizedBox(height: 24),
  ];

  List<Widget> _actions(AuthFeedback? feedback) {
    final canSubmit = !_busy && (_mode != _Mode.forgot || !_waitingToResend);
    return [
      if (_mode == _Mode.signIn)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: _busy ? null : () => _show(_Mode.forgot),
            child: const Text('Forgot password?'),
          ),
        )
      else
        const SizedBox(height: 24),
      if (feedback != null) ...[
        _FeedbackMessage(feedback),
        const SizedBox(height: 16),
      ],
      FilledButton(
        onPressed: canSubmit ? _submit : null,
        child: Text(_busy ? 'Please wait…' : _action),
      ),
      if (_mode == _Mode.forgot)
        TextButton(
          onPressed: _busy
              ? null
              : () {
                  if (_form.currentState!.validate()) _show(_Mode.verifyCode);
                },
          child: const Text('I already have a code'),
        ),
      if (_mode == _Mode.verifyCode) ...[
        TextButton(
          onPressed: _busy || _waitingToResend
              ? null
              : () => _submit(_Action.resend),
          child: Text(
            _waitingToResend ? 'Resend in ${_secondsLeft}s' : 'Resend code',
          ),
        ),
        TextButton(
          onPressed: _busy ? null : () => _show(_Mode.forgot),
          child: const Text('Change email'),
        ),
      ],
      if (AppConfig.googleEnabled &&
          (_mode == _Mode.signIn || _mode == _Mode.register))
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _submit(_Action.google),
          icon: const Icon(Icons.login),
          label: const Text('Continue with Google'),
        ),
      TextButton(
        onPressed: _busy
            ? null
            : _mode == _Mode.signIn
            ? () => _show(_Mode.register)
            : _backToSignIn,
        child: Text(switch (_mode) {
          _Mode.signIn => 'Create an account',
          _Mode.register => 'Already have an account? Sign in',
          _Mode.forgot || _Mode.verifyCode => 'Back to sign in',
          _Mode.recovery => 'Cancel and sign out',
        }),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final notice = AuthFeedback.forNotice(AuthScope.of(context).notice);
    final feedback = notice ?? _feedback;
    return PopScope(
      canPop: _mode == _Mode.signIn,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _mode != _Mode.signIn) _backToSignIn();
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(30),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Form(
                  key: _form,
                  // Switching modes creates fresh validation and visibility
                  // state. Only the email stays prefilled for recovery.
                  child: Column(
                    key: ValueKey(_mode),
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ..._header(),
                      ..._fields(),
                      ..._actions(feedback),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FeedbackMessage extends StatelessWidget {
  const _FeedbackMessage(this.feedback);
  final AuthFeedback feedback;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = feedback.isError ? colors.error : colors.primary;
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          Icon(
            feedback.isError ? Icons.error_outline : Icons.info_outline,
            color: color,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              feedback.text,
              key: const Key('auth-message'),
              style: TextStyle(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
