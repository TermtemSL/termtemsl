# TermtemSL Flutter app

The app uses Supabase Auth for sign-in and the [Go API](../backend-go/README.md)
for translation, history and lessons. Use Flutter with Dart 3.13 or newer.

## Local browser setup

Start the [backend services](../README.md#installation-guide) first. For the
steps below, work in `termtem_signlanguage_ai/`.

1. Copy [`config/dev.example.json`](config/dev.example.json) to `config/dev.json`
   if it doesn't exist. Git ignores the local file.
2. Set `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` using the same Supabase project
   as Go. Use the public publishable key or legacy anon key. Never use a secret,
   service-role key, database password, or JWT signing secret in Flutter.
3. Enable the Email provider in Supabase Authentication. With email confirmation
   enabled, confirm the account before signing in. Set the confirmation redirect
   / Site URL to your app address in Supabase URL Configuration.
4. Run the web app in Chrome.

   ```sh
   flutter pub get
   flutter run -d chrome --web-hostname localhost --web-port 3000 --dart-define-from-file=config/dev.json
   ```

Go permits browser requests from `http://localhost:3000` and
`http://127.0.0.1:3000`. For a different web origin, update the
[Go CORS configuration](../backend-go/middleware/cors.go) and restart Go.

## Password recovery by email code

1. Open [Supabase Email Templates](https://supabase.com/dashboard/project/_/auth/templates)
   for the same project as `config/dev.json`. Select **Reset password**.
2. Set the subject to **Your Nong Termtem password reset code**.
3. Replace the full HTML body with [reset-password.html](../supabase/templates/reset-password.html).
   Keep `{{ .Token }}` exactly as written and save. The hosted project does
   not pick up changes to the file automatically.
4. Request a **new** email from the updated app. Previous emails still contain
   links. Leave the Magic Link and Confirm Signup templates unchanged.

The app verifies the code with `OtpType.recovery`. The template applies to all
clients using the same Supabase project. Coordinate the change with any older
clients that still expect reset links. For delivery issues, check the
[email template](https://supabase.com/docs/guides/auth/auth-email-templates)
and [SMTP settings](https://supabase.com/docs/guides/auth/auth-smtp).

### Test the flow

1. Choose **Forgot password?**, enter the account email, and tap **Send reset code**.
   The next screen is the same for registered and unknown addresses.
2. Read the newest email on any device. Enter the code in the app and tap
   **Verify code**. The app accepts 6–10 digits and preserves leading zeroes.
   **Resend code** becomes available after 60 seconds. If the app was closed,
   re-enter the email and choose **I already have a code**.
3. After verification, enter the new password twice and tap **Update password**
   within 15 minutes. This in-app time limit starts after verification. Supabase
   controls the validity of the emailed code separately.
4. Sign in with the new password. The app requests sign-out on all devices
   after the update. Cancelling discards only the temporary session.

Registration and reset require at least 15 characters for new passwords.
Existing passwords still work at sign-in. Match this policy in Supabase Auth
for server-side enforcement. The Flutter UI and API token provider block a
recovery session from entering the main app. That client-side guard does not
restrict a token presented directly to an API.

Run `flutter test test/password_recovery_test.dart test/widget_test.dart test/auth_service_test.dart`
for mocked checks. They send no email and change no real password.

## Recorded and live translation

Open **Translate** and choose a video up to 32 MiB or select **Record clip** to
capture up to 10 seconds without audio. Review the clip, then select
**Start Translation**. The result shows the label, confidence and model or
mock mode. Use localhost or HTTPS for browser camera access.

**Live translation** records a two-second clip and waits for its prediction before
recording the next one. The displayed round trip excludes recording time. During
this wait gestures are missed. Stop releases the camera and discards late
results. An in-flight request can finish on the server. Hiding the app stops
capture. Restart it explicitly when you return.

Switching tabs pauses the preview and keeps the clip, result and history
switch in memory. A pending translation can finish on another tab. Use **×**
to clear the clip and result. Signing out or restarting clears the tab state.

**Save predictions to history** starts off. It applies only to uploads and
manual recordings in model mode. History shows 50 results per page and allows deletion.
History, lesson progress and the admin directory require the
[database migrations](../backend-go/database/README.md). If a history write
fails, the app still displays the prediction.

## Optional Google sign-in

Keep `ENABLE_GOOGLE_LOGIN` false until configuration is complete.

1. Create a Google OAuth web client and configure Google's consent screen. Add
   Supabase's callback (`https://PROJECT_REF.supabase.co/auth/v1/callback`) to its
   authorized redirect URIs.
2. Enable Google in Supabase Authentication → Providers and enter the Google
   client ID/secret there. Never put the Google client secret in Flutter.
3. Allow `http://localhost:3000` in Supabase Authentication → URL Configuration →
   Redirect URLs. Use a stable port so redirects and the PKCE verifier share the
   same browser origin.
4. Set `ENABLE_GOOGLE_LOGIN` to true in the local config and restart Flutter.
   The button uses Supabase's browser OAuth flow and the same session gate.
5. For Android/iOS, also allow `io.termtemsl.app://login-callback/` in Supabase.
   Callback schemes are registered in the Android/iOS/macOS projects. Windows
   and Linux native OAuth callback registration is not included; use web first.

Test the full redirect in the target browser or device after following the
[Supabase Google sign-in guide](https://supabase.com/docs/guides/auth/social-login/auth-google).

## Native targets

- **Android emulator** — Set `API_BASE_URL` in `config/dev.json` to
  `http://10.0.2.2:8080`. The example file uses a browser loopback address.
- **iOS** — The Xcode project targets iOS 15 or later and uses Swift Package Manager.
- **Physical devices** — Use a reachable HTTPS API address. On a phone,
  `localhost` points to the phone itself.

With the target device selected, run `flutter run --dart-define-from-file=config/dev.json`.

## Verification

```sh
flutter analyze
flutter test
flutter build web --dart-define-from-file=config/dev.json
```

On a target device, check the following with a test account.

- Sign in, reload, then sign out from Profile. Confirm protected screens close.
- Deny camera permission, retry, then record and preview a clip. Start live
  translation and put the app in the background. Capture should stop.
- Save a manual prediction. Confirm a second account cannot see it. Return
  to the original account, delete the entry and reopen History.
- Complete a practice step in Education and check that Home reflects it.
  Only an approved administrator should see **Admin users** in Profile.
