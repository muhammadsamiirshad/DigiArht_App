import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'env.dart';

/// Road distance for the transport estimate (FR-20).
/// With ORS_API_KEY: OpenRouteService (free plan, heavy-goods-vehicle profile). Without it, or when the service
/// cannot answer: 1.3 x the straight-line distance, marked approximate.
class RoadDistance {
  const RoadDistance(this.km, {required this.approximate, required this.provider, this.minutes});
  final double km;
  final bool approximate;
  final String provider; // openrouteservice | straight_line_x1.3
  final double? minutes;

  static const roadFactor = 1.3;

  static double haversineKm(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371.0;
    double rad(double d) => d * math.pi / 180;
    final a = math.pow(math.sin(rad(lat2 - lat1) / 2), 2) +
        math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(rad(lng2 - lng1) / 2), 2);
    return 2 * r * math.asin(math.sqrt(a.toDouble()));
  }

  static RoadDistance estimate(double fromLat, double fromLng, double toLat, double toLng) => RoadDistance(
      (haversineKm(fromLat, fromLng, toLat, toLng) * roadFactor * 10).round() / 10,
      approximate: true,
      provider: 'straight_line_x$roadFactor');

  static Future<RoadDistance> between(double fromLat, double fromLng, double toLat, double toLng) async {
    if (!Env.routingConfigured) return estimate(fromLat, fromLng, toLat, toLng);
    try {
      final uri = Uri.https('api.openrouteservice.org', '/v2/directions/driving-hgv', {
        'api_key': Env.orsApiKey,
        'start': '$fromLng,$fromLat',
        'end': '$toLng,$toLat',
      });
      final res = await http.get(uri, headers: {'Accept': 'application/geo+json'}).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return estimate(fromLat, fromLng, toLat, toLng);
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final summary = ((j['features'] as List).first as Map)['properties']['summary'] as Map;
      final meters = (summary['distance'] as num).toDouble();
      final secs = (summary['duration'] as num?)?.toDouble();
      return RoadDistance((meters / 100).round() / 10,
          approximate: false, provider: 'openrouteservice', minutes: secs == null ? null : secs / 60);
    } catch (_) {
      return estimate(fromLat, fromLng, toLat, toLng);
    }
  }
}

/// Freight calculator (screen 16): trips x road distance x rate per km + labour, per 40 kg, and the bid that
/// still breaks even at a resale price. Pure arithmetic, tested in test/logic_test.dart.
class Freight {
  Freight({required this.distanceKm, required this.ratePerKm, required this.truckCapacityKg,
      required this.quantityKg, required this.labour, this.resalePer40kg, this.returnTrip = false});
  final double distanceKm;
  final double ratePerKm;
  final double truckCapacityKg;
  final double quantityKg;
  final double labour;
  final double? resalePer40kg;
  final bool returnTrip;

  int get trips => truckCapacityKg <= 0 ? 1 : math.max(1, (quantityKg / truckCapacityKg).ceil());
  double get tripKm => distanceKm * (returnTrip ? 2 : 1);
  double get total => trips * tripKm * ratePerKm + labour;
  double get per40kg => quantityKg <= 0 ? 0 : total / (quantityKg / 40);

  /// The highest bid per 40 kg that still covers transport at the resale price; null without a resale price.
  double? get breakEvenBid => resalePer40kg == null ? null : resalePer40kg! - per40kg;

  /// Profit for a bid at the resale price, for the whole lot.
  double? marginFor(num bidPer40kg) =>
      resalePer40kg == null ? null : (resalePer40kg! - bidPer40kg - per40kg) * (quantityKg / 40);
}
