/// Build-time settings, from config/dev.json:
///   flutter run --dart-define-from-file=config/dev.json
/// Only public values go here: the Supabase publishable (anon) key is designed to be in an app.
/// The Supabase secret / service key never goes in the app (SEC-10).
class Env {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// Your grading model's address: it receives one photo and returns its grade (docs/MODEL_ENDPOINT.md).
  /// Empty = not connected yet: the app uses the labelled demo grader instead.
  static const modelApiUrl = String.fromEnvironment('MODEL_API_URL');

  /// Optional: sent as "Authorization: Bearer <key>" if your endpoint wants one. It is visible to anyone who
  /// unpacks the app, so use it only to keep casual traffic away, never as a real secret.
  static const modelApiKey = String.fromEnvironment('MODEL_API_KEY');

  /// Name of the file field the endpoint reads the photo from (FastAPI: the UploadFile parameter's name).
  static const modelImageField = String.fromEnvironment('MODEL_IMAGE_FIELD', defaultValue: 'image');

  /// Seconds to wait for one photo's grade. A sleeping server can take a minute to wake up.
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
  static bool get modelConnected => modelApiUrl.isNotEmpty;
}
