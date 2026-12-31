import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/config/app_config.dart';
import 'screens/login_screen.dart';
import 'screens/main_screen.dart';
import 'services/auth_scope.dart';
import 'services/auth_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (AppConfig.supabaseUrl.isEmpty || AppConfig.supabaseKey.isEmpty) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              'Supabase configuration is missing. See the Flutter README.',
            ),
          ),
        ),
      ),
    );
    return;
  }
  try {
    final storage = AppSessionStorage(AppConfig.supabaseUrl);
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabaseKey,
      debug: false,
      authOptions: FlutterAuthClientOptions(
        localStorage: storage,
        authFlowType: AuthFlowType.pkce,
        detectSessionInUriPredicate: AppConfig.isAuthCallback,
      ),
    );
    runApp(
      MyApp(auth: AuthService(Supabase.instance.client, storage: storage)),
    );
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              'Unable to start sign-in. Check your connection and restart the app.',
            ),
          ),
        ),
      ),
    );
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key, required this.auth});
  final AuthController auth;
  @override
  Widget build(BuildContext context) => AuthScope(
    auth: auth,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Termtem',
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.teal),
      home: ListenableBuilder(
        listenable: auth,
        // Changing accounts clears all protected routes, even the camera.
        builder: (context, _) {
          if (auth.isRecovering) {
            return LoginScreen(
              key: ValueKey(auth.recoveryDeadline),
              recovery: true,
            );
          }
          return _SessionNavigation(
            key: ValueKey(auth.isSignedIn ? auth.user!.id : 'signed-out'),
            signedIn: auth.isSignedIn,
          );
        },
      ),
    ),
  );
}

class _SessionNavigation extends StatefulWidget {
  const _SessionNavigation({super.key, required this.signedIn});
  final bool signedIn;

  @override
  State<_SessionNavigation> createState() => _SessionNavigationState();
}

class _SessionNavigationState extends State<_SessionNavigation> {
  final _navigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) => NavigatorPopHandler<Object?>(
    // Send Android's back gesture to the active page so its resources close.
    onPopWithResult: (_) => _navigator.currentState?.maybePop(),
    child: Navigator(
      key: _navigator,
      onGenerateRoute: (_) => MaterialPageRoute<void>(
        builder: (_) =>
            widget.signedIn ? const MainScreen() : const LoginScreen(),
      ),
    ),
  );
}
