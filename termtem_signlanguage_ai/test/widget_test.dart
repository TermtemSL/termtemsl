import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:termtem_signlanguage_ai/main.dart';
import 'package:termtem_signlanguage_ai/screens/login_screen.dart';
import 'package:termtem_signlanguage_ai/screens/main_screen.dart';
import 'package:termtem_signlanguage_ai/services/auth_service.dart';

class FakeAuth extends AuthController {
  bool signedIn = false;
  bool confirmationRequired = false;
  String? error;
  final resetEmails = <String>[];
  final verifications = <(String, String)>[];
  String? updatedPassword;

  @override
  DateTime? recoveryDeadline;

  void beginRecovery() {
    recoveryDeadline = DateTime.now().add(const Duration(minutes: 15));
    notifyListeners();
  }

  @override
  Future<void> requestPasswordReset(String email) async {
    resetEmails.add(email);
  }

  @override
  Future<void> verifyPasswordResetCode(String email, String code) async {
    verifications.add((email, code));
    if (code != '01234567') {
      throw const AuthException('private detail', code: 'otp_expired');
    }
    beginRecovery();
  }

  @override
  Future<void> updatePassword(String password) async {
    updatedPassword = password;
    notice = AuthNotice.passwordChanged;
    await signOut();
  }

  @override
  bool get isSignedIn => signedIn;
  @override
  User? get user => signedIn
      ? User(
          id: 'test-user',
          appMetadata: {},
          userMetadata: {'full_name': 'Test Member'},
          aud: 'authenticated',
          email: 'member@example.com',
          createdAt: '2026-01-01T00:00:00Z',
        )
      : null;
  @override
  Future<void> signIn(String email, String password) async {
    if (error != null) throw AuthException(error!);
    signedIn = true;
    notifyListeners();
  }

  @override
  Future<bool> signUp(String name, String email, String password) async {
    if (confirmationRequired) return false;
    signedIn = true;
    notifyListeners();
    return true;
  }

  @override
  Future<void> signInWithGoogle() async {}
  @override
  Future<String> accessToken() async => 'test-token';
  @override
  Future<void> signOut() async {
    signedIn = false;
    recoveryDeadline = null;
    notifyListeners();
  }
}

void main() {
  testWidgets('forgot password keeps only the email and limits resends', (
    tester,
  ) async {
    final auth = FakeAuth();
    addTearDown(auth.dispose);
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MyApp(auth: auth));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, 'invalid');
    await tester.enterText(fields.last, 'private password');
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(fields, findsOneWidget);
    expect(find.text('invalid'), findsOneWidget);
    expect(find.text('private password'), findsNothing);
    await tester.tap(find.text('Send reset code'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid email'), findsOneWidget);
    expect(auth.resetEmails, isEmpty);
    await tester.enterText(fields, 'member@example.com');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(auth.resetEmails, ['member@example.com']);
    expect(find.textContaining('If an account exists'), findsOneWidget);
    expect(find.text('Verify code'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).autofillHints,
      contains(AutofillHints.oneTimeCode),
    );
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Resend in 60s'))
          .onPressed,
      isNull,
    );
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    await tester.enterText(fields, '123456');
    await tester.ensureVisible(find.text('Resend code'));
    await tester.tap(find.text('Resend code'));
    await tester.pumpAndSettle();
    expect(auth.resetEmails, ['member@example.com', 'member@example.com']);
    expect(auth.verifications, isEmpty);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    await tester.ensureVisible(find.text('Back to sign in'));
    await tester.tap(find.text('Back to sign in'));
    await tester.pumpAndSettle();
    expect(find.text('member@example.com'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).last).obscureText,
      isTrue,
    );
    expect(find.text('private password'), findsNothing);
  });

  testWidgets('only a verified recovery code opens the new password screen', (
    tester,
  ) async {
    final auth = FakeAuth();
    addTearDown(auth.dispose);
    await tester.pumpWidget(MyApp(auth: auth));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    final field = find.byType(TextFormField);
    await tester.enterText(field, 'member@example.com');
    await tester.tap(find.text('Send reset code'));
    await tester.pumpAndSettle();
    await tester.enterText(field, '123');
    await tester.tap(find.text('Verify code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter the full code'), findsOneWidget);
    expect(auth.verifications, isEmpty);
    await tester.enterText(field, '000000');
    await tester.tap(find.text('Verify code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('incorrect or expired'), findsOneWidget);
    expect(find.textContaining('private detail'), findsNothing);
    expect(find.text('Update password'), findsNothing);
    await tester.enterText(field, '0123 4567');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(auth.verifications.last, ('member@example.com', '01234567'));
    expect(find.text('Update password'), findsOneWidget);
    expect(find.byType(MainScreen), findsNothing);
  });

  testWidgets(
    'a user can return with a code or correct the email without resending',
    (tester) async {
      final auth = FakeAuth();
      addTearDown(auth.dispose);
      await tester.pumpWidget(MyApp(auth: auth));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Forgot password?'));
      await tester.pumpAndSettle();
      final field = find.byType(TextFormField);
      await tester.enterText(field, 'typo@example.com');
      await tester.tap(find.text('I already have a code'));
      await tester.pumpAndSettle();
      await tester.enterText(field, '123456');
      await tester.tap(find.text('Change email'));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'member@example.com');
      await tester.tap(find.text('I already have a code'));
      await tester.pumpAndSettle();
      expect(find.text('123456'), findsNothing);
      await tester.enterText(field, '01234567');
      await tester.tap(find.text('Verify code'));
      await tester.pumpAndSettle();
      expect(auth.verifications.single, ('member@example.com', '01234567'));
      expect(auth.resetEmails, isEmpty);
      expect(auth.isRecovering, isTrue);
    },
  );

  testWidgets('password visibility is independent and resets when inactive', (
    tester,
  ) async {
    final auth = FakeAuth();
    addTearDown(auth.dispose);
    await tester.pumpWidget(MyApp(auth: auth));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    TextField field(int index) => tester.widget<TextField>(fields.at(index));
    expect(field(1).obscureText, isTrue);
    await tester.enterText(fields.at(1), 'password--123');
    await tester.tap(find.byTooltip('Show password'));
    await tester.pumpAndSettle();
    expect(field(1).obscureText, isFalse);
    expect(field(1).smartDashesType, SmartDashesType.disabled);
    expect(field(1).smartQuotesType, SmartQuotesType.disabled);
    await tester.tap(find.byTooltip('Hide password'));
    await tester.pumpAndSettle();
    expect(field(1).obscureText, isTrue);
    expect(field(1).controller!.text, 'password--123');
    await tester.tap(find.text('Create an account'));
    await tester.pumpAndSettle();
    expect(field(2).controller!.text, isEmpty);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pumpAndSettle();
    expect(field(2).obscureText, isFalse);
    expect(field(3).obscureText, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(field(2).obscureText, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('recovery replaces protected routes and requires a fresh login', (
    tester,
  ) async {
    final auth = FakeAuth()..signedIn = true;
    addTearDown(auth.dispose);
    await tester.pumpWidget(MyApp(auth: auth));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.account_circle_outlined));
    await tester.pumpAndSettle();
    auth.beginRecovery();
    await tester.pumpAndSettle();
    expect(find.text('Profile'), findsNothing);
    expect(find.byType(MainScreen), findsNothing);
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.first, 'short');
    await tester.enterText(fields.last, 'other');
    await tester.tap(find.text('Update password'));
    await tester.pumpAndSettle();
    expect(find.text('Use at least 15 characters'), findsOneWidget);
    expect(find.text('Passwords do not match'), findsOneWidget);
    expect(auth.updatedPassword, isNull);
    await tester.enterText(fields.first, 'a long new passphrase');
    await tester.enterText(fields.last, 'a long new passphrase');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(auth.updatedPassword, 'a long new passphrase');
    expect(find.textContaining('Password updated'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.byType(MainScreen), findsNothing);
  });

  testWidgets('back from a cold reset signs out without changing a password', (
    tester,
  ) async {
    final auth = FakeAuth()..beginRecovery();
    addTearDown(auth.dispose);
    await tester.pumpWidget(MyApp(auth: auth));
    await tester.pumpAndSettle();
    expect(find.text('Update password'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(auth.isRecovering, isFalse);
    expect(auth.updatedPassword, isNull);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets(
    'login gates screens, displays auth errors, and logout clears profile',
    (tester) async {
      final auth = FakeAuth();
      addTearDown(auth.dispose);
      await tester.pumpWidget(MyApp(auth: auth));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(MainScreen), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid email'), findsOneWidget);
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'member@example.com',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'password123');
      auth.error = 'Invalid login credentials';
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('email or password is incorrect'),
        findsOneWidget,
      );
      auth.error = null;
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(find.byType(MainScreen), findsOneWidget);
      await tester.tap(find.byIcon(Icons.account_circle_outlined));
      await tester.pumpAndSettle();
      expect(find.text('member@example.com'), findsWidgets);
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign out'));
      await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(MainScreen), findsNothing);
      expect(find.text('member@example.com'), findsNothing);
    },
  );

  testWidgets(
    'system back closes a protected page and leaves the session intact',
    (tester) async {
      final auth = FakeAuth()..signedIn = true;
      addTearDown(auth.dispose);
      await tester.pumpWidget(MyApp(auth: auth));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.account_circle_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Profile'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Profile'), findsNothing);
      expect(find.byType(MainScreen), findsOneWidget);
    },
  );

  testWidgets('restored session opens main screen', (tester) async {
    final auth = FakeAuth()..signedIn = true;
    addTearDown(auth.dispose);
    await tester.pumpWidget(MyApp(auth: auth));
    await tester.pumpAndSettle();
    expect(find.byType(MainScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
  });

  testWidgets(
    'signup requiring email confirmation stays outside main screens',
    (tester) async {
      final auth = FakeAuth()..confirmationRequired = true;
      addTearDown(auth.dispose);
      await tester.pumpWidget(MyApp(auth: auth));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create an account'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Member');
      await tester.enterText(fields.at(1), 'member@example.com');
      await tester.enterText(fields.at(2), 'a long new passphrase');
      await tester.enterText(fields.at(3), 'a long new passphrase');
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Create account'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Check your inbox for a confirmation link'),
        findsOneWidget,
      );
      expect(find.byType(MainScreen), findsNothing);
    },
  );
}
