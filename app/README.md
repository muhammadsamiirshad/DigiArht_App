# DigiArht app (Flutter)

Android app for farmers and arthis, plus the admin console (`lib/main_admin.dart`, Flutter web).
Build and run instructions: see the [main README](../README.md).

```bash
cp config/dev.example.json config/dev.json     # then fill in SUPABASE_URL and SUPABASE_ANON_KEY
flutter pub get
flutter run --dart-define-from-file=config/dev.json                                   # phone
flutter run -d chrome -t lib/main_admin.dart --dart-define-from-file=config/dev.json  # admin console
flutter build apk --release --split-per-abi --dart-define-from-file=config/dev.json   # APK
```
