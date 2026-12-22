import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/models.dart';
import '../data/repository.dart';

final supabaseProvider = Provider<SupabaseClient>((ref) => Supabase.instance.client);
final repoProvider = Provider<Repository>((ref) => Repository(ref.watch(supabaseProvider)));

/// Sign-in state; changes when the user signs in or out.
final authStateProvider = StreamProvider<AuthState>((ref) => ref.watch(supabaseProvider).auth.onAuthStateChange);

/// The signed-in user's id. Changes only on sign-in / sign-out, not on the hourly token refresh, so screens
/// that depend on it do not reload for nothing (performance).
final currentUserIdProvider = Provider<String?>((ref) {
  ref.watch(authStateProvider.select((s) => s.valueOrNull?.session?.user.id));
  return ref.watch(supabaseProvider).auth.currentUser?.id;
});

/// The signed-in user's profile (null = signed in but no profile yet -> role screen).
final profileProvider = FutureProvider<Profile?>((ref) async {
  ref.watch(currentUserIdProvider);
  return ref.watch(repoProvider).myProfile();
});

/// The agent's verification, rating and penalty (FR-17, FR-26); null for other roles.
final agentStatusProvider = FutureProvider<AgentStatus?>((ref) async {
  final p = await ref.watch(profileProvider.future);
  if (p?.role != UserRole.agent) return null;
  return ref.watch(repoProvider).myAgentStatus();
});

final appConfigProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  ref.watch(currentUserIdProvider);
  try {
    return await ref.watch(repoProvider).appConfig();
  } catch (_) {
    return const {
      'photos_required': 3, 'capture_preset': 'max', 'upload_max_side': 1600, 'min_bid_increment': 10,
      'level_tolerance_deg': 8,
    };
  }
});

final latestRateProvider = FutureProvider<MarketRate?>((ref) => ref.watch(repoProvider).latestRate());

/// The agent's latest identity check (screens 09-11, 26); null if none yet.
final kycProvider = FutureProvider<KycSubmission?>((ref) async {
  final p = await ref.watch(profileProvider.future);
  if (p?.role != UserRole.agent) return null;
  return ref.watch(repoProvider).latestKyc();
});

final myListingsProvider = FutureProvider<List<Listing>>((ref) {
  ref.watch(currentUserIdProvider);
  return ref.watch(repoProvider).myListings();
});

final myBidsProvider = FutureProvider<List<MyBid>>((ref) {
  ref.watch(currentUserIdProvider);
  return ref.watch(repoProvider).myBids();
});

final myDealsProvider = FutureProvider<List<Deal>>((ref) {
  ref.watch(currentUserIdProvider);
  return ref.watch(repoProvider).myDeals();
});

final priceBoardProvider = FutureProvider<List<MarketBoardRow>>((ref) => ref.watch(repoProvider).priceBoard());

/// Online or not, for the offline banner (screen 44).
final onlineProvider = StreamProvider<bool>((ref) async* {
  final c = Connectivity();
  bool on(List<ConnectivityResult> r) => r.any((x) => x != ConnectivityResult.none);
  try {
    yield on(await c.checkConnectivity());
  } catch (_) {
    yield true;
  }
  yield* c.onConnectivityChanged.map(on);
});

/// This app's version, for the update check (screen 48) and the settings screen.
final appVersionProvider = FutureProvider<String>((ref) async {
  try {
    return (await PackageInfo.fromPlatform()).version;
  } catch (_) {
    return '0.0.0';
  }
});

/// Dark, light or follow the phone (screen 42). Dark is the design's default.
class ThemeController extends StateNotifier<ThemeMode> {
  ThemeController(this._prefs) : super(_read(_prefs.getString('theme')));
  final SharedPreferences _prefs;

  static ThemeMode _read(String? v) =>
      switch (v) { 'light' => ThemeMode.light, 'system' => ThemeMode.system, _ => ThemeMode.dark };

  Future<void> set(ThemeMode m) async {
    await _prefs.setString('theme', m.name);
    state = m;
  }
}

final themeModeProvider =
    StateNotifierProvider<ThemeController, ThemeMode>((ref) => ThemeController(ref.watch(prefsProvider)));

/// Display size: how much of the screen one point of the design takes. Compact (the default) fits about
/// 15 % more on every screen, like a higher-DPI display; Standard is the phone's own size.
enum DisplaySize {
  compact(0.86),
  standard(1.0);

  const DisplaySize(this.scale);
  final double scale;
}

class DisplaySizeController extends StateNotifier<DisplaySize> {
  DisplaySizeController(this._prefs)
      : super(_prefs.getString('display_size') == 'standard' ? DisplaySize.standard : DisplaySize.compact);
  final SharedPreferences _prefs;

  Future<void> set(DisplaySize s) async {
    await _prefs.setString('display_size', s.name);
    state = s;
  }
}

final displaySizeProvider = StateNotifierProvider<DisplaySizeController, DisplaySize>(
    (ref) => DisplaySizeController(ref.watch(prefsProvider)));

/// The agent's last freight inputs, kept on the phone (screen 16).
class FreightPrefs {
  FreightPrefs(this._prefs);
  final SharedPreferences _prefs;
  double get ratePerKm => _prefs.getDouble('freight_rate') ?? 120;
  double get truckKg => _prefs.getDouble('freight_truck') ?? 10000;
  double get labour => _prefs.getDouble('freight_labour') ?? 2000;
  bool get returnTrip => _prefs.getBool('freight_return') ?? false;
  Future<void> save({required double rate, required double truck, required double labour, required bool returnTrip}) async {
    await _prefs.setDouble('freight_rate', rate);
    await _prefs.setDouble('freight_truck', truck);
    await _prefs.setDouble('freight_labour', labour);
    await _prefs.setBool('freight_return', returnTrip);
  }
}

final freightPrefsProvider = Provider<FreightPrefs>((ref) => FreightPrefs(ref.watch(prefsProvider)));

/// Freight per 40 kg the agent worked out for a listing, used by the margin preview on the bid screen.
final freightPer40Provider = StateProvider.family<double?, String>((ref, listingId) => null);

/// Resale price per 40 kg the agent expects (break-even and margin), kept on the phone.
final resalePriceProvider = StateProvider<double?>((ref) {
  final v = ref.watch(prefsProvider).getDouble('resale_price');
  return v;
});

/// The inbox, live (FR-28). One shared stream for the bell, the badge and the notifications screen.
final notificationsStreamProvider = StreamProvider<List<AppNotification>>((ref) {
  final uid = ref.watch(currentUserIdProvider);
  if (uid == null) return Stream.value(const <AppNotification>[]);
  return ref.watch(repoProvider).notifications();
});

final unreadCountProvider = Provider<int>((ref) =>
    ref.watch(notificationsStreamProvider).valueOrNull?.where((n) => n.readAt == null).length ?? 0);

/// Interface language (FR-03). Stored on the phone and in the profile.
class LocaleController extends StateNotifier<Locale> {
  LocaleController(this._prefs) : super(Locale(_prefs.getString('lang') ?? 'ur'));
  final SharedPreferences _prefs;

  bool get chosen => _prefs.getString('lang') != null;

  Future<void> set(String lang) async {
    await _prefs.setString('lang', lang);
    state = Locale(lang);
  }
}

final prefsProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError('overridden in main()'));
final localeProvider =
    StateNotifierProvider<LocaleController, Locale>((ref) => LocaleController(ref.watch(prefsProvider)));
