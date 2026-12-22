import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin/admin_app.dart';
import 'core/env.dart';

/// The administrator web console (Fig. 4.2: "Admin web console", a Flutter web build of this project).
/// Run:    flutter run -d chrome -t lib/main_admin.dart --dart-define-from-file=config/dev.json
/// Build:  flutter build web -t lib/main_admin.dart --dart-define-from-file=config/dev.json
///         and put build/web/ on any static host (for example Netlify or GitHub Pages, both free).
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
