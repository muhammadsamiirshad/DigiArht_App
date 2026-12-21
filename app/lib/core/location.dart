import 'package:geolocator/geolocator.dart';

class LocationException implements Exception {
  LocationException(this.code);
  final String code; // LOCATION_OFF | LOCATION_DENIED | LOCATION_DENIED_FOREVER | LOCATION_TIMEOUT | LOCATION_NOT_IN_MANIFEST
  @override
  String toString() => 'LocationException($code)';
}

/// The phone's GPS position (FR-06, FR-18).
/// Indoors a precise fix can take long: after 15 s it falls back to the last known position, then to a
/// coarser fix, and only then gives up with LOCATION_TIMEOUT.
Future<Position> currentPosition() async {
  if (!await Geolocator.isLocationServiceEnabled()) throw LocationException('LOCATION_OFF');
  LocationPermission p;
  try {
    p = await Geolocator.checkPermission();
  } catch (e) {
    // the Android project lacks <uses-permission ... ACCESS_FINE_LOCATION> (docs/V3_SETUP.md, step 0)
    if ('$e'.contains('PermissionDefinitionsNotFound') || '$e'.contains('manifest')) {
      throw LocationException('LOCATION_NOT_IN_MANIFEST');
    }
    rethrow;
  }
  if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
  if (p == LocationPermission.deniedForever) throw LocationException('LOCATION_DENIED_FOREVER');
  if (p == LocationPermission.denied) throw LocationException('LOCATION_DENIED');
  try {
    return await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 15)),
    );
  } catch (_) {
    try {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) return last;
    } catch (_) {}
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 20)),
      );
    } catch (_) {
      throw LocationException('LOCATION_TIMEOUT');
    }
  }
}

/// Opens the phone's settings for the problem in [code].
Future<void> openLocationFix(String code) async {
  if (code == 'LOCATION_OFF' || code == 'LOCATION_TIMEOUT') {
    await Geolocator.openLocationSettings();
  } else {
    await Geolocator.openAppSettings();
  }
}
