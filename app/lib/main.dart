import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/env.dart';
import 'core/features.dart';
import 'core/push.dart';
import 'core/theme.dart';
import 'grading/demo_grader.dart';
import 'features/auth/auth_gate.dart';
import 'features/notifications/notifications_screen.dart';
import 'l10n/l10n.dart';
import 'state/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Env.isConfigured) {
    runApp(const _MissingConfig());
    return;
  }
  await Supabase.initialize(url: Env.supabaseUrl, publishableKey: Env.supabaseAnonKey);
  if (Features.push) await Push.init();
  final prefs = await SharedPreferences.getInstance();
  DemoGrader.mode = prefs.getString('demo_mode') ?? 'cycle';   // used only until MODEL_API_URL is set
  runApp(ProviderScope(overrides: [prefsProvider.overrideWithValue(prefs)], child: const DigiArhtApp()));
}

class DigiArhtApp extends ConsumerStatefulWidget {
  const DigiArhtApp({super.key});
  @override
  ConsumerState<DigiArhtApp> createState() => _DigiArhtAppState();
}

class _DigiArhtAppState extends ConsumerState<DigiArhtApp> {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    ref.read(repoProvider).wakeModel();                  // a sleeping model server loads while the user signs in
    // register this phone for pushes whenever a user is signed in
    ref.read(supabaseProvider).auth.onAuthStateChange.listen((s) {
      if (s.event == AuthChangeEvent.signedIn || s.event == AuthChangeEvent.initialSession) {
        if (s.session != null) Push.registerToken(ref.read(supabaseProvider));
      }
    });
    // a push while the app is open: nothing pops up; the bell's badge and the inbox update live
    // a push tapped while the app was in the background, or that opened the app
    Push.opened.listen(_openPush);
    Push.initial().then((m) {
      if (m != null) Future.delayed(const Duration(seconds: 2), () => _openPush(m));
    });
  }

  Future<void> _openPush(RemoteMessage m) async {
    final nav = _navigator.currentState;
    final kind = m.data['kind'] as String?;
    if (nav == null || kind == null) return;
    final role = (await ref.read(profileProvider.future))?.role;
    openNotificationTarget(nav, role, kind, Map<String, dynamic>.from(m.data));
  }

  @override
  Widget build(BuildContext context) {
    final locale = ref.watch(localeProvider);
    return MaterialApp(
      title: 'DigiArht',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messenger,
      navigatorKey: _navigator,
      theme: AppTheme.light(urdu: locale.languageCode == 'ur'),
      darkTheme: AppTheme.dark(urdu: locale.languageCode == 'ur'),
      themeMode: ref.watch(themeModeProvider),
      builder: (context, child) => _AppFrame(child: child ?? const SizedBox.shrink()),
      locale: locale,
      supportedLocales: L10n.supported,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const AuthGate(),
    );
  }
}

/// Every screen: the offline strip on top (screen 44).
class _AppFrame extends ConsumerWidget {
  const _AppFrame({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(onlineProvider).valueOrNull ?? true;
    if (online) return child;
    return Column(children: [
      const OfflineBanner(),
      Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: child)),
    ]);
  }
}

class _MissingConfig extends StatelessWidget {
  const _MissingConfig();
  @override
  Widget build(BuildContext context) => const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Missing settings.\nRun with:  flutter run --dart-define-from-file=config/dev.json',
                  textAlign: TextAlign.center),
            ),
          ),
        ),
      );
}
