import 'env.dart';

/// Which parts of the app are switched on. Everything in the design document is on, with Supabase as the
/// backend. Two parts use free outside services and switch on when their keys are in config/dev.json:
///   * push notifications to a closed app (FR-28): Firebase Cloud Messaging + the Supabase Edge Function
///     "push" (docs/PUSH_SETUP.md). Without it, notifications still arrive live in the in-app inbox.
///   * road distances (FR-20): OpenRouteService. Without it, 1.3 x the straight line, marked approximate.
///
/// CORE_ONLY=true (flutter run ... --dart-define=CORE_ONLY=true) gives the smaller demo of phase 1.
class Features {
  static const coreOnly = bool.fromEnvironment('CORE_ONLY', defaultValue: false);

  static const quickCheck = true;
  static const map = !coreOnly;
  static const transportEstimate = !coreOnly;
  static const dealCompletion = !coreOnly;
  static const agentVerification = !coreOnly;
  static bool get push => Env.firebaseConfigured;
}
