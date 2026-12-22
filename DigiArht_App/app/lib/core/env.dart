/// Build-time settings, from config/dev.json:
///   flutter run --dart-define-from-file=config/dev.json
/// Only public values go here: the Supabase publishable (anon) key is designed to be in an app.
/// The Supabase secret / service key never goes in the app (SEC-10).
class Env {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// Base address of the DigiArht grading API, e.g. https://jackmuller7007-usbro.hf.space (docs/GRADING_API.md).
  static const modelApiUrl =
      String.fromEnvironment('MODEL_API_URL', defaultValue: 'https://jackmuller7007-usbro.hf.space');

  /// Sent as the X-API-Key header. It can be read out of an APK, so it only keeps casual traffic away.
  /// Never commit it: it lives in config/dev.json (git-ignored) or a GitHub Actions secret.
  static const modelApiKey = String.fromEnvironment('MODEL_API_KEY');

  /// Seconds to wait for one photo's grade. A sleeping server can take up to 90 s to wake up.
  static const modelTimeoutSeconds = int.fromEnvironment('MODEL_TIMEOUT_SECONDS', defaultValue: 90);

  /// OpenRouteService key for road distances (FR-20). Free plan: 2,000 routes a day. Empty = 1.3 x the
  /// straight line, marked approximate. Like the model key it is visible inside the app: use a free key only.
  static const orsApiKey = String.fromEnvironment('ORS_API_KEY');

  /// Firebase (push, FR-28). Copy the four values from android/app/google-services.json (docs/PUSH_SETUP.md).
  /// Empty = no push; notifications still arrive in the in-app inbox, live.
  static const firebaseApiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const firebaseAppId = String.fromEnvironment('FIREBASE_APP_ID');
  static const firebaseSenderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const firebaseProjectId = String.fromEnvironment('FIREBASE_PROJECT_ID');

  /// Map tiles. The default is the OpenStreetMap server (free; fair use, attribution shown on the map).
  static const tileUrl =
      String.fromEnvironment('MAP_TILE_URL', defaultValue: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png');

  static bool get firebaseConfigured =>
      firebaseApiKey.isNotEmpty && firebaseAppId.isNotEmpty && firebaseSenderId.isNotEmpty && firebaseProjectId.isNotEmpty;
  static bool get routingConfigured => orsApiKey.isNotEmpty;

  static bool get isConfigured => supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
  static bool get modelConnected => modelApiUrl.isNotEmpty && modelApiKey.isNotEmpty;

  /// MODEL_API_URL without a trailing slash or endpoint path, so either form works in the config.
  static String get modelBaseUrl {
    var u = modelApiUrl.trim();
    final i = u.indexOf('/digiarht');
    if (i > 0) u = u.substring(0, i);
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }
}
