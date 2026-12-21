import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin/admin_app.dart';
import 'core/env.dart';

/// The administrator web console (Fig. 4.2: "Admin web console", Flutter web build served by the app server).
/// Build:  flutter build web -t lib/main_admin.dart --base-href /console/ --dart-define-from-file=config/prod.json
/// then copy build/web/* to server/admin_web/. The server serves it at https://<api-domain>/console/.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Env.supabaseUrl.isEmpty || Env.supabaseAnonKey.isEmpty) {
    runApp(const MaterialApp(
        home: Scaffold(body: Center(child: Text('Missing settings. Build with --dart-define-from-file=config/prod.json')))));
    return;
  }
  await Supabase.initialize(url: Env.supabaseUrl, publishableKey: Env.supabaseAnonKey);
  runApp(const AdminApp());
}
