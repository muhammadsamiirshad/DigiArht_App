import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../core/format.dart';
import '../../core/location.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../common/map_widgets.dart';
import '../common/district_picker.dart';
import '../common/widgets.dart';
import '../notifications/notifications_screen.dart';
import 'agent_listing_screen.dart';
import 'agent_shell.dart';
import 'filter_sheet.dart';
import 'freight_screen.dart';
import 'nearby_state.dart';

/// Screen 12 (FR-18): active listings on an OpenStreetMap map within the chosen distance, coloured by grade.
/// Locations are rounded to about 2 km until a deal (PR-02), so each pin is a rough place.
class RadarTab extends ConsumerStatefulWidget {
  const RadarTab({super.key});
  @override
  ConsumerState<RadarTab> createState() => _RadarTabState();
}

class _RadarTabState extends ConsumerState<RadarTab> {
  MarketListing? _selected;

  double _zoomFor(double km) => (14.3 - math.log(km) / math.ln2).clamp(6.0, 15.0);

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final filter = ref.watch(nearbyFilterProvider);
    final pos = ref.watch(agentPositionProvider);
    final listings = ref.watch(filteredNearbyProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('mandi_radar')),
        actions: [
          NotificationBell(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsScreen()))),
        ],
      ),
      body: Column(children: [
        const BiddingStatusStrip(),
        Expanded(
          child: pos.when(
            loading: () => Loading(text: context.tr('getting_location')),
            error: (e, _) => LocationProblem(error: e),
            data: (p) {
              final me = LatLng(p.latitude, p.longitude);
              final items = listings.valueOrNull ?? const <MarketListing>[];
              return Stack(children: [
                FlutterMap(
                  key: ValueKey('map-${filter.radiusKm}-${p.latitude.toStringAsFixed(3)}'),
                  options: MapOptions(
                    initialCenter: me,
                    initialZoom: _zoomFor(filter.radiusKm),
                    onTap: (_, __) => setState(() => _selected = null),
                  ),
                  children: [
                    osmTiles(),
                    CircleLayer(circles: [
                      CircleMarker(
                        point: me,
                        radius: filter.radiusKm * 1000,
                        useRadiusInMeter: true,
                        color: c.primary.withValues(alpha: 0.06),
                        borderColor: c.primary.withValues(alpha: 0.5),
                        borderStrokeWidth: 1.5,
                      ),
                    ]),
                    MarkerLayer(markers: [
                      Marker(
                        point: me,
                        width: 22,
                        height: 22,
                        child: Container(
                          decoration: BoxDecoration(
                            color: c.primary,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3),
                            boxShadow: [BoxShadow(color: c.primary.withValues(alpha: .5), blurRadius: 10)],
                          ),
                        ),
                      ),
                      for (final l in items)
                        Marker(
                          point: LatLng(l.lat, l.lng),
                          width: 46,
                          height: 46,
                          child: GestureDetector(
                            onTap: () => setState(() => _selected = l),
                            child: _Pin(listing: l, selected: _selected?.id == l.id),
                          ),
                        ),
                    ]),
                    osmAttribution(),
                  ],
                ),
                Positioned(
                  top: 12,
                  left: 12,
                  right: 12,
                  child: Row(children: [
                    _chip(context, Icons.grass, context.tr('maize_corn')),
                    const SizedBox(width: 8),
                    _chip(context, Icons.radar, '${filter.radiusKm.round()} km', onTap: () => showFilterSheet(context, ref)),
                    const Spacer(),
                    _roundButton(context, Badge(
                      isLabelVisible: filter.activeCount > 0,
                      label: Text('${filter.activeCount}'),
                      child: const Icon(Icons.tune),
                    ), () => showFilterSheet(context, ref)),
                    const SizedBox(width: 8),
                    _roundButton(context, const Icon(Icons.my_location), () {
                      ref.read(manualCenterProvider.notifier).state = null;
                      ref.invalidate(agentPositionProvider);
                      ref.invalidate(nearbyProvider);
                    }),
                  ]),
                ),
                if (p.fallback)
                  Positioned(
                    bottom: _selected == null ? 60 : null,
                    top: _selected == null ? null : 64,
                    left: 12,
                    right: 12,
                    child: InfoBanner(
                      text: context.tr('using_okara'),
                      icon: Icons.location_searching,
                      color: c.warning,
                      action: context.tr('try_gps_again'),
                      onAction: () {
                        ref.read(manualCenterProvider.notifier).state = null;
                        ref.invalidate(agentPositionProvider);
                      },
                    ),
                  ),
                if (listings.isLoading)
                  const Positioned(top: 64, left: 0, right: 0, child: Center(child: _Pill(child: _MiniSpinner()))),
                if (!listings.isLoading && items.isEmpty)
                  Positioned(
                    top: 64,
                    left: 24,
                    right: 24,
                    child: AppCard(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(context.tr('no_lots_nearby', {'km': filter.radiusKm.round()}),
                            textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
                        if (filter.radiusKm < 100)
                          TextButton(
                            onPressed: () => ref.read(nearbyFilterProvider.notifier).state =
                                filter.copyWith(radiusKm: math.min(100.0, filter.radiusKm * 2)),
                            child: Text(context.tr('expand_radius', {'km': math.min(100.0, filter.radiusKm * 2).round()})),
                          ),
                      ]),
                    ),
                  ),
                if (listings.hasError)
                  Positioned(
                    top: 64,
                    left: 24,
                    right: 24,
                    child: InfoBanner(
                      text: errorText(context, listings.error!),
                      color: c.danger,
                      action: context.tr('retry'),
                      onAction: () => ref.invalidate(nearbyProvider),
                    ),
                  ),
                if (_selected != null)
                  Positioned(left: 12, right: 12, bottom: 12, child: _SelectedCard(listing: _selected!)),
                if (_selected == null && items.isNotEmpty)
                  Positioned(
                    bottom: 16,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: _Pill(
                        child: Text(context.tr('n_lots_in_radius', {'n': items.length, 'km': filter.radiusKm.round()}),
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ),
              ]);
            },
          ),
        ),
      ]),
    );
  }

  Widget _chip(BuildContext context, IconData icon, String text, {VoidCallback? onTap}) => Material(
        color: context.c.surface,
        shape: StadiumBorder(side: BorderSide(color: context.c.border)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 16, color: context.c.primary),
              const SizedBox(width: 6),
              Text(text, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            ]),
          ),
        ),
      );

  Widget _roundButton(BuildContext context, Widget icon, VoidCallback onTap) => Material(
        color: context.c.surface,
        shape: CircleBorder(side: BorderSide(color: context.c.border)),
        child: IconButton(onPressed: onTap, icon: icon),
      );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: context.c.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: context.c.border),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8)],
        ),
        child: child,
      );
}

class _MiniSpinner extends StatelessWidget {
  const _MiniSpinner();
  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));
}

class _Pin extends StatelessWidget {
  const _Pin({required this.listing, required this.selected});
  final MarketListing listing;
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final col = AppTheme.gradeColor(listing.grade);
    return AnimatedScale(
      scale: selected ? 1.2 : 1,
      duration: const Duration(milliseconds: 150),
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: col,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: selected ? 3 : 2),
          boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 6)],
        ),
        child: Text(AppTheme.gradeLetter(listing.grade),
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)),
      ),
    );
  }
}

class _SelectedCard extends StatelessWidget {
  const _SelectedCard({required this.listing});
  final MarketListing listing;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final l = listing;
    return AppCard(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${context.tr('maize_corn')} · ${munText(l.quantityKg)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              Text('${districtLabel(context, l.district)}${l.distanceKm == null ? '' : ' · ${l.distanceKm!.toStringAsFixed(1)} km'}',
                  style: TextStyle(color: c.textSecondary, fontSize: 13)),
            ]),
          ),
          GradeBadge(grade: l.grade, score: l.qualityScore),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _kv(context, context.tr('reserve_price'), rs(l.minPrice))),
          Expanded(
              child: _kv(context, context.tr('highest_bid'), l.highestBid == null ? '—' : rs(l.highestBid),
                  color: l.highestBid == null ? c.textMuted : c.success)),
          Expanded(child: _kv(context, context.tr('bids'), '${l.bidCount}')),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => FreightScreen(listing: l))),
              icon: const Icon(Icons.local_shipping_outlined, size: 20),
              label: Text(context.tr('freight')),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => AgentListingScreen(listingId: l.id))),
              child: Text(context.tr('view_and_bid')),
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _kv(BuildContext context, String k, String v, {Color? color}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(k, style: TextStyle(color: context.c.textSecondary, fontSize: 12)),
        Text(v, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
      ]);
}

/// When the phone's location cannot be read: say why, open the right settings, or use Okara for now.
class LocationProblem extends ConsumerWidget {
  const LocationProblem({super.key, required this.error});
  final Object error;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final code = error is LocationException ? (error as LocationException).code : null;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(child: IconCircle(icon: Icons.location_off_outlined, color: c.warning, size: 80)),
          const SizedBox(height: 16),
          Text(context.tr('location_needed_title'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(errorText(context, error), textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary, height: 1.4)),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: () {
              ref.read(manualCenterProvider.notifier).state = null;
              ref.invalidate(agentPositionProvider);
            },
            icon: const Icon(Icons.my_location),
            label: Text(context.tr('try_gps_again')),
          ),
          if (code != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => openLocationFix(code),
              icon: const Icon(Icons.settings_outlined),
              label: Text(context.tr('open_settings')),
            ),
          ],
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => ref.read(manualCenterProvider.notifier).state = okaraMarket,
            child: Text(context.tr('use_okara_for_now')),
          ),
        ]),
      ),
    );
  }
}
