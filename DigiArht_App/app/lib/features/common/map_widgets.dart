import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/env.dart';
import '../../core/theme.dart';

/// OpenStreetMap tiles (free; the map must credit OpenStreetMap, done by [osmAttribution]).
TileLayer osmTiles() => TileLayer(
      urlTemplate: Env.tileUrl,
      userAgentPackageName: 'pk.edu.uet.digiarht',
      maxZoom: 19,
    );

Widget osmAttribution() => RichAttributionWidget(
      showFlutterMapAttribution: false,
      attributions: [
        TextSourceAttribution('OpenStreetMap contributors',
            onTap: () => launchUrl(Uri.parse('https://www.openstreetmap.org/copyright'),
                mode: LaunchMode.externalApplication)),
      ],
    );

/// A small map with one pin (listing location, deal location).
class MiniMap extends StatelessWidget {
  const MiniMap({super.key, required this.lat, required this.lng, this.height = 160, this.zoom = 14, this.radiusM,
      this.interactive = true});
  final double lat;
  final double lng;
  final double height;
  final double zoom;
  /// draw a circle instead of a pin (an approximate location, PR-02)
  final double? radiusM;
  /// pinch to zoom and drag to look around (the pin stays on the GPS point)
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    final p = LatLng(lat, lng);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: SizedBox(
        height: height,
        child: FlutterMap(
          options: MapOptions(
            initialCenter: p,
            initialZoom: zoom,
            interactionOptions: InteractionOptions(
                flags: interactive ? InteractiveFlag.pinchZoom | InteractiveFlag.drag | InteractiveFlag.doubleTapZoom
                    : InteractiveFlag.none),
          ),
          children: [
            osmTiles(),
            if (radiusM != null)
              CircleLayer(circles: [
                CircleMarker(
                  point: p,
                  radius: radiusM!,
                  useRadiusInMeter: true,
                  color: context.c.primary.withValues(alpha: 0.18),
                  borderColor: context.c.primary,
                  borderStrokeWidth: 2,
                ),
              ])
            else
              MarkerLayer(markers: [
                Marker(
                  point: p,
                  width: 44,
                  height: 44,
                  alignment: Alignment.topCenter,
                  child: Icon(Icons.location_on, color: context.c.danger, size: 44),
                ),
              ]),
            osmAttribution(),
          ],
        ),
      ),
    );
  }
}
