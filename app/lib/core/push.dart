import 'dart:async';
import 'dart:developer' as developer;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'env.dart';

/// Push notifications (FR-28, EIR-05) through Firebase Cloud Messaging.
///
/// Push is on when the four FIREBASE_* values are in the build settings (docs/PUSH_SETUP.md). Without them the
/// app still works: notifications then arrive only in the in-app inbox while the app is open.
///
/// The phone's token is saved in profiles.fcm_token; the Supabase Edge Function "push" sends to it whenever a
/// row is added to public.notifications.
class Push {
  Push._();

  static bool _ready = false;
  static StreamSubscription<String>? _tokenRefresh;

  /// True when Firebase started, so this build can receive pushes.
  static bool get ready => _ready;

  static Future<void> init() async {
    if (kIsWeb || !Env.firebaseConfigured) return; // the admin console does not use push
    try {
      // options from the build settings, so no google-services Gradle plugin is needed
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: Env.firebaseApiKey,
          appId: Env.firebaseAppId,
          messagingSenderId: Env.firebaseSenderId,
          projectId: Env.firebaseProjectId,
        ),
      );
      _ready = true;
    } catch (e) {
      _log('Firebase did not start', e);
    }
  }

  /// Asks for permission (Android 13+ shows the system dialog once) and saves this phone's token.
  static Future<void> registerToken(SupabaseClient supabase) async {
    if (!_ready) return;
    try {
      final fm = FirebaseMessaging.instance;
      await fm.requestPermission();
      final token = await fm.getToken();
      if (token != null) await _save(supabase, token);
      await _tokenRefresh?.cancel();
      _tokenRefresh = fm.onTokenRefresh.listen((t) => _save(supabase, t));
    } catch (e) {
      _log('could not get a push token', e);
    }
  }

  /// On sign-out: this phone should no longer get the account's pushes.
  static Future<void> unregister(SupabaseClient supabase) async {
    if (!_ready) return;
    await _tokenRefresh?.cancel();
    _tokenRefresh = null;
    await _save(supabase, null);
  }

  static Future<void> _save(SupabaseClient supabase, String? token) async {
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;
    try {
      await supabase.from('profiles').update({'fcm_token': token}).eq('id', uid);
    } catch (e) {
      _log('could not save the push token', e);
    }
  }

  /// A push the user tapped while the app was in the background.
  static Stream<RemoteMessage> get opened => _ready ? FirebaseMessaging.onMessageOpenedApp : const Stream.empty();

  /// The push that started the app, if any.
  static Future<RemoteMessage?> initial() async => _ready ? FirebaseMessaging.instance.getInitialMessage() : null;

  /// Developer log only (visible in the debugger, never shown to users).
  static void _log(String what, Object error) => developer.log('$what: $error', name: 'push');
}
