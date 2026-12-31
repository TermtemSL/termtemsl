# Termtem Flutter

The redesigned app requires a Supabase session before opening its main screens.
Email/password sign-in and registration use Supabase Auth. The SDK persists the
session and refreshes tokens. Logout clears local authentication and protected
navigation. Profile name/email come from the signed-in user.

Use a Flutter SDK with Dart 3.13 or newer for the resolved dependencies.

## Local browser setup

1. Copy `config/dev.example.json` to `config/dev.json` (an ignored local file).
2. Set `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` using the same Supabase project
   as Go. Use the public publishable key or legacy anon key. Never use a secret,
   service-role key, database password, or JWT signing secret in Flutter.
3. Enable the Email provider in Supabase Authentication. With email confirmation
   enabled, confirm the account before signing in. Set the confirmation redirect
   / Site URL to your app address in Supabase URL Configuration.
4. Start Go and Python from the repository root:

   ```sh
   docker compose up -d --build
   ```

   Alternatively, keep Python in Docker and run `go run .` from `backend-go`.
   Restart any existing Go process to load the browser CORS changes. Do not run
   local Go and container Go on port 8080 together.
5. From this Flutter directory:

   ```sh
   flutter pub get
   flutter run -d chrome --web-hostname localhost --web-port 3000 --dart-define-from-file=config/dev.json
   ```

Go permits browser requests from `http://localhost:3000` and
`http://127.0.0.1:3000`, including the Authorization header. Before hosting the
app elsewhere, explicitly add its trusted frontend origin to Go's BrowserCORS
configuration. Deploy the API over HTTPS.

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

## Video flow

Flutter requests the current Supabase token, refreshing an expired session, then
posts multipart field `video` to Go's `/api/videos/process` on port 8080. Go
verifies the token and forwards to Python. Flutter displays the returned label,
confidence, and model/mock mode. Prediction confidence is not a guarantee of
correctness. The client enforces 32 MiB, reports server errors, and bounds waiting
time. Leaving the screen closes the HTTP client; Python may continue processing
an already-submitted video.

Uploads no longer call Python directly. No prediction history/profile database
is implemented here; other redesigned feature cards and chat remain demo UI.

## Google sign-in (optional, not configured by this repository)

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

Google OAuth still requires a live provider/redirect test after dashboard setup.
Official setup: https://supabase.com/docs/guides/auth/social-login/auth-google

## Native targets

For an Android emulator, set `API_BASE_URL` to `http://10.0.2.2:8080` (also the
native Android default). Debug cleartext access is scoped to the emulator host.
Physical devices need a reachable HTTPS API URL; their localhost is the device,
not your development machine. Native runtime behavior must be verified on the
target device. macOS network and user-selected file entitlements are included.

## Verification

```sh
flutter analyze
flutter test
flutter build web --dart-define-from-file=config/dev.json
```

Before merging into `frontend/ui_redesign`, verify live sign-in, registration and
confirmation, browser reload/session restoration, video preview/upload/prediction,
logout (including from Profile), and rejection of wrong credentials. Google is a
separate verification once configured. Do not commit the local config file.
