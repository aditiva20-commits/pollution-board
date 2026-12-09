import 'package:flutter/material.dart';

import 'config.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'services/pending_uploads.dart';
import 'session.dart';
import 'theme.dart';

final navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PendingUploads.I.load();
  runApp(const PollutionBoardApp());
  Session.I.restore();
}

class PollutionBoardApp extends StatelessWidget {
  const PollutionBoardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConfig.appName,
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: Gov.theme(Brightness.light),
      darkTheme: Gov.theme(Brightness.dark),
      themeMode: ThemeMode.light,
      home: ListenableBuilder(
        listenable: Session.I,
        builder: (context, _) {
          if (!Session.I.ready) return const _Splash();
          if (!Session.I.loggedIn) {
            // e.g. session expired while deep in a screen: return to the login screen
            WidgetsBinding.instance.addPostFrameCallback((_) => navigatorKey.currentState?.popUntil((r) => r.isFirst));
          }
          return Session.I.loggedIn ? const HomeScreen() : const LoginScreen();
        },
      ),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();
  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: CircularProgressIndicator()));
}
