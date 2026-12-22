import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/location.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../common/district_picker.dart';
import '../common/widgets.dart';
import 'agent_listing_screen.dart';
import 'agent_shell.dart';
import 'filter_sheet.dart';
import 'nearby_state.dart';
import 'radar_tab.dart' show LocationProblem;

/// Screen 14: the same listings as the radar, as a list, nearest first.
class ListingsTab extends ConsumerWidget {
  const ListingsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final filter = ref.watch(nearbyFilterProvider);
    final listings = ref.watch(filteredNearbyProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('nearby_listings'))),
      body: Column(children: [
        const BiddingStatusStrip(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(children: [
            Expanded(
              child: TextField(
                decoration: InputDecoration(
                  hintText: context.tr('search_district'),
                  prefixIcon: const Icon(Icons.search),
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onChanged: (v) => ref.read(nearbyFilterProvider.notifier).state =
                    ref.read(nearbyFilterProvider).copyWith(search: v.trim()),
              ),
            ),
            const SizedBox(width: 8),
            Material(
              color: c.surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: c.border)),
              child: IconButton(
                onPressed: () => showFilterSheet(context, ref),
                icon: Badge(isLabelVisible: filter.activeCount > 0, label: Text('${filter.activeCount}'), child: const Icon(Icons.tune)),
              ),
            ),
          ]),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(nearbyProvider);
              await ref.read(nearbyProvider.future);
            },
            child: listings.when(
              skipLoadingOnRefresh: true,
              loading: () => const SkeletonList(),
              error: (e, _) => ListView(children: [
                SizedBox(
                  height: 460,
                  child: e is LocationException
                      ? LocationProblem(error: e)
                      : ErrorView(error: e, onRetry: () => ref.invalidate(nearbyProvider)),
                ),
              ]),
              data: (items) => items.isEmpty
                  ? ListView(children: [
                      SizedBox(
                        height: 420,
                        child: EmptyView(
                          icon: Icons.radar,
                          title: context.tr('no_lots_title'),
                          text: context.tr('no_lots_nearby', {'km': filter.radiusKm.round()}),
                          action: context.tr('change_filters'),
                          onAction: () => showFilterSheet(context, ref),
                        ),
                      ),
                    ])
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      itemCount: items.length + 1,
                      itemBuilder: (context, i) => i == 0
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(context.tr('n_lots_in_radius', {'n': items.length, 'km': filter.radiusKm.round()}),
                                  style: TextStyle(color: c.textSecondary)),
                            )
                          : MarketListingCard(listing: items[i - 1]),
                    ),
            ),
          ),
        ),
      ]),
    );
  }
}

class MarketListingCard extends StatelessWidget {
  const MarketListingCard({super.key, required this.listing});
  final MarketListing listing;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final l = listing;
    return AppCard(
      margin: const EdgeInsets.only(bottom: 12),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AgentListingScreen(listingId: l.id))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: AppTheme.gradeColor(l.grade).withValues(alpha: .15), borderRadius: BorderRadius.circular(12)),
            child: Icon(Icons.grass, color: AppTheme.gradeColor(l.grade)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${context.tr('maize_corn')} · ${munText(l.quantityKg)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              Text(
                [
                  if (l.district != null) districtLabel(context, l.district),
                  if (l.distanceKm != null) '${l.distanceKm!.toStringAsFixed(1)} km',
                  transportText(context, l.transportTerms),
                ].join(' · '),
                style: TextStyle(color: c.textSecondary, fontSize: 13),
              ),
            ]),
          ),
          GradeBadge(grade: l.grade, score: l.qualityScore),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('reserve_price'), style: TextStyle(color: c.textSecondary, fontSize: 12)),
              Text(rs(l.minPrice), style: const TextStyle(fontWeight: FontWeight.w600)),
            ]),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('highest_bid'), style: TextStyle(color: c.textSecondary, fontSize: 12)),
              Text(l.highestBid == null ? '—' : rs(l.highestBid),
                  style: TextStyle(fontWeight: FontWeight.w700, color: l.highestBid == null ? c.textMuted : c.success)),
            ]),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(96, 42)),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AgentListingScreen(listingId: l.id))),
            child: Text(context.tr('place_bid')),
          ),
        ]),
      ]),
    );
  }
}
