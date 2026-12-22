import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';
import 'farmer_listing_screen.dart';

Color listingStatusColor(BuildContext context, String s) => switch (s) {
      ListingStatus.active => context.c.success,
      ListingStatus.inFulfilment => context.c.primary,
      ListingStatus.completed => context.c.textSecondary,
      ListingStatus.withdrawn => context.c.danger,
      _ => context.c.warning,
    };

/// One of the farmer's listings (screens 29, 38).
class ListingCard extends ConsumerWidget {
  const ListingCard({super.key, required this.listing});
  final Listing listing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final l = listing;
    final sc = listingStatusColor(context, l.status);
    return AppCard(
      margin: const EdgeInsets.only(bottom: 12),
      borderColor: l.status == ListingStatus.active ? c.success.withValues(alpha: .5) : null,
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FarmerListingScreen(listingId: l.id)));
        ref.invalidate(myListingsProvider);
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          StatusPill(statusText(context, l.status), color: sc,
              icon: l.status == ListingStatus.active ? Icons.circle : null),
          const Spacer(),
          Text('#${l.id.substring(0, 6).toUpperCase()}', style: TextStyle(color: c.textMuted, fontSize: 12)),
        ]),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('maize_corn'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(qtyText(l.quantityKg), style: TextStyle(color: c.textSecondary)),
            ]),
          ),
          if (l.isGraded) GradeBadge(grade: l.grade, score: l.qualityScore, demo: l.flags.demo),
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
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(context.tr('highest_bid'), style: TextStyle(color: c.textSecondary, fontSize: 12)),
              Text(l.highestBid == null ? '—' : rs(l.highestBid),
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18,
                      color: l.highestBid == null ? c.textMuted : c.success)),
            ]),
          ),
        ]),
        if (l.status == ListingStatus.active) ...[
          const SizedBox(height: 10),
          Row(children: [
            Icon(Icons.gavel, size: 16, color: c.textSecondary),
            const SizedBox(width: 6),
            Text(context.tr('n_bids', {'n': l.bidCount}), style: TextStyle(color: c.textSecondary, fontSize: 13)),
            const Spacer(),
            Text(context.tr('open_arrow'), style: TextStyle(color: c.primary, fontWeight: FontWeight.w600)),
          ]),
        ],
        if (l.status == ListingStatus.draft) ...[
          const SizedBox(height: 10),
          Text(context.tr(l.isGraded ? 'draft_ready_publish' : 'draft_needs_photos'),
              style: TextStyle(color: c.warning, fontSize: 13)),
        ],
      ]),
    );
  }
}

/// Screen 38: my listings by state.
class MyListingsTab extends ConsumerWidget {
  const MyListingsTab({super.key, required this.onCreate});
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listings = ref.watch(myListingsProvider);
    final tabs = <(String, bool Function(Listing))>[
      ('tab_active', (l) => l.status == ListingStatus.active || l.status == ListingStatus.inFulfilment),
      ('tab_drafts', (l) => l.status == ListingStatus.draft),
      ('tab_completed', (l) => l.status == ListingStatus.completed),
      ('tab_withdrawn', (l) => l.status == ListingStatus.withdrawn),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('my_listings')),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              for (final t in tabs)
                Tab(
                  text: listings.valueOrNull == null
                      ? context.tr(t.$1)
                      : '${context.tr(t.$1)} (${listings.value!.where(t.$2).length})',
                ),
            ],
          ),
        ),
        body: AsyncBody<List<Listing>>(
          value: listings,
          onRetry: () => ref.invalidate(myListingsProvider),
          data: (all) => TabBarView(children: [
            for (final t in tabs)
              RefreshIndicator(
                onRefresh: () async {
                  ref.invalidate(myListingsProvider);
                  await ref.read(myListingsProvider.future);
                },
                child: Builder(builder: (context) {
                  final items = all.where(t.$2).toList();
                  if (items.isEmpty) {
                    return ListView(children: [
                      SizedBox(
                        height: 420,
                        child: EmptyView(
                          icon: Icons.inventory_2_outlined,
                          text: context.tr('no_listings'),
                          action: t.$1 == 'tab_active' ? context.tr('create_listing') : null,
                          onAction: t.$1 == 'tab_active' ? onCreate : null,
                        ),
                      ),
                    ]);
                  }
                  return ListView(padding: const EdgeInsets.all(16), children: [
                    for (final l in items) ListingCard(listing: l),
                  ]);
                }),
              ),
          ]),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: onCreate,
          backgroundColor: context.c.primary,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add),
          label: Text(context.tr('list_harvest')),
        ),
      ),
    );
  }
}
