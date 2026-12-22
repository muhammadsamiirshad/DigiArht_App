import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'env.dart';

/// Push notifications (FR-28, EIR-05). The app also works without Firebase: then only the in-app inbox is used.
class Push {
  static bool _ready = false;
  static bool get ready => _ready;

  static Future<void> init() async {
    if (kIsWeb || !Env.firebaseConfigured) return; // the admin console does not use push
    try {
      // options from config/dev.json, so no google-services Gradle plugin is needed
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
      debugPrint('Firebase not configured: $e');
    }
  }

  /// Save this phone's push token in the user's profile (profiles.fcm_token, Fig. 4.18).
  static Future<void> registerToken(SupabaseClient supabase) async {
    if (!_ready) return;
    try {
      final fm = FirebaseMessaging.instance;
      await fm.requestPermission();
      final token = await fm.getToken();
      if (token != null) await _save(supabase, token);
      fm.onTokenRefresh.listen((t) => _save(supabase, t));
    } catch (e) {
      debugPrint('push token error: $e');
    }
  }

  static Future<void> _save(SupabaseClient supabase, String? token) async {
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;
    try {
      await supabase.from('profiles').update({'fcm_token': token}).eq('id', uid);
    } catch (e) {
      debugPrint('could not save push token: $e');
    }
  }

  static Future<void> unregister(SupabaseClient supabase) async {
    if (!_ready) return;
    await _save(supabase, null);
  }

  /// A push received while the app is open
  static Stream<RemoteMessage> get foreground => _ready ? FirebaseMessaging.onMessage : const Stream.empty();

  /// A push the user tapped (app in background)
  static Stream<RemoteMessage> get opened => _ready ? FirebaseMessaging.onMessageOpenedApp : const Stream.empty();

  /// The push that started the app, if any
  static Future<RemoteMessage?> initial() async => _ready ? FirebaseMessaging.instance.getInitialMessage() : null;
}
