import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/districts.dart';
import '../../core/location.dart';
import '../../data/models.dart';
import '../../state/providers.dart';

/// The agent's filters (FR-18, FR-19, screen 13), shared by the radar map and the list.
class NearbyFilter {
  const NearbyFilter({this.radiusKm = 50, this.minMun, this.grades = const {}, this.transport, this.search = ''});
  final double radiusKm;
  final double? minMun;
  final Set<String> grades; // empty = all
  final String? transport; // null = any
  final String search;

  NearbyFilter copyWith({double? radiusKm, double? Function()? minMun, Set<String>? grades, String? Function()? transport,
          String? search}) =>
      NearbyFilter(
        radiusKm: radiusKm ?? this.radiusKm,
        minMun: minMun != null ? minMun() : this.minMun,
        grades: grades ?? this.grades,
        transport: transport != null ? transport() : this.transport,
        search: search ?? this.search,
      );

  int get activeCount => (minMun != null ? 1 : 0) + (grades.isNotEmpty ? 1 : 0) + (transport != null ? 1 : 0);

  @override
  bool operator ==(Object other) =>
      other is NearbyFilter &&
      other.radiusKm == radiusKm &&
      other.minMun == minMun &&
      other.transport == transport &&
      other.search == search &&
      other.grades.length == grades.length &&
      other.grades.containsAll(grades);

  @override
  int get hashCode => Object.hash(radiusKm, minMun, transport, search, Object.hashAllUnordered(grades));
}

final nearbyFilterProvider = StateProvider<NearbyFilter>((ref) => const NearbyFilter());

/// Where the agent is (or the place chosen instead when GPS cannot be used).
class GeoPoint {
  const GeoPoint(this.latitude, this.longitude, {this.fallback = false});
  final double latitude;
  final double longitude;
  /// true = not the phone's GPS (e.g. Okara grain market, chosen by the agent)
  final bool fallback;
}

/// Okara grain market: used only when the agent chooses it because GPS is not available.
const okaraMarket = GeoPoint(30.8138, 73.4534, fallback: true);

/// Set when the agent taps "Use Okara for now"; cleared on "Try GPS again".
final manualCenterProvider = StateProvider<GeoPoint?>((ref) => null);

/// The phone's position; refreshed by invalidating.
final agentPositionProvider = FutureProvider<GeoPoint>((ref) async {
  final manual = ref.watch(manualCenterProvider);
  if (manual != null) return manual;
  final Position p = await currentPosition();
  return GeoPoint(p.latitude, p.longitude);
});

/// Active listings within the radius (rpc nearby_listings: quantity, grade and distance worked out in the database).
final nearbyProvider = FutureProvider<List<MarketListing>>((ref) async {
  final f = ref.watch(nearbyFilterProvider.select((f) => (f.radiusKm, f.minMun, f.grades)));
  final pos = await ref.watch(agentPositionProvider.future);
  return ref.watch(repoProvider).nearby(
        lat: pos.latitude,
        lng: pos.longitude,
        radiusKm: f.$1,
        minQty: f.$2 == null ? null : f.$2! * 40,
        grades: f.$3.isEmpty ? null : f.$3.toList(),
      );
});

/// The list after the filters that are applied on the phone (transport terms, search by district).
final filteredNearbyProvider = Provider<AsyncValue<List<MarketListing>>>((ref) {
  final f = ref.watch(nearbyFilterProvider);
  return ref.watch(nearbyProvider).whenData((all) => all.where((l) {
        if (f.transport != null && l.transportTerms != f.transport) return false;
        if (f.search.isNotEmpty && !_districtMatches(l.district, f.search)) return false;
        return true;
      }).toList());
});

/// The search box on the listings tab: the district in English or Urdu, or one of its other names.
bool _districtMatches(String? district, String query) {
  if (district == null) return false;
  final q = query.trim().toLowerCase();
  if (district.toLowerCase().contains(q)) return true;
  final d = Districts.byName(district);
  return d != null && Districts.search(query).contains(d);
}
