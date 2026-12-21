import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';
import '../deals/deal_screen.dart';
import 'agent_listing_screen.dart';
import 'place_bid_screen.dart';

/// Screen 20: my bids. Active (highest or outbid), Won (accepted -> the deal), History (closed).
class MyBidsTab extends ConsumerWidget {
  const MyBidsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bids = ref.watch(myBidsProvider);
    // only the latest bid per listing matters for the "active" view
    List<MyBid> latestPerListing(List<MyBid> all) {
      final seen = <String>{};
      return [for (final b in all) if (seen.add(b.listingId)) b];
    }

    final tabs = <(String, List<MyBid> Function(List<MyBid>))>[
      ('tab_active', (all) => latestPerListing(all.where((b) => b.status == 'active').toList())),
      ('tab_won', (all) => all.where((b) => b.status == 'accepted').toList()),
      ('tab_history', (all) => all.where((b) => b.status == 'closed').toList()),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('my_bids')),
          bottom: TabBar(tabs: [
            for (final t in tabs)
              Tab(text: bids.valueOrNull == null ? context.tr(t.$1) : '${context.tr(t.$1)} (${t.$2(bids.value!).length})'),
          ]),
        ),
        body: AsyncBody<List<MyBid>>(
          value: bids,
          onRetry: () => ref.invalidate(myBidsProvider),
          data: (all) => TabBarView(children: [
            for (final t in tabs)
              RefreshIndicator(
                onRefresh: () async {
                  ref.invalidate(myBidsProvider);
                  await ref.read(myBidsProvider.future);
                },
                child: Builder(builder: (context) {
                  final items = t.$2(all);
                  if (items.isEmpty) {
                    return ListView(children: [
                      SizedBox(
                        height: 400,
                        child: EmptyView(icon: Icons.gavel_outlined, title: context.tr('no_bids_title'), text: context.tr('no_bids_body')),
                      ),
                    ]);
                  }
                  return ListView(padding: const EdgeInsets.all(16), children: [for (final b in items) _BidCard(bid: b)]);
                }),
              ),
          ]),
        ),
      ),
    );
  }
}

class _BidCard extends ConsumerWidget {
  const _BidCard({required this.bid});
  final MyBid bid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final b = bid;
    final (label, color, icon) = switch (b.status) {
      'accepted' => ('won', c.success, Icons.emoji_events_outlined),
      'closed' => ('bid_status_closed', c.textSecondary, Icons.lock_outline),
      _ => b.isHighest ? ('highest', c.success, Icons.trending_up) : ('outbid', c.danger, Icons.trending_down),
    };
    Future<void> open() async {
      if (b.status == 'accepted') {
        final d = await ref.read(repoProvider).dealForListing(b.listingId);
        if (d != null && context.mounted) {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => DealScreen(dealId: d.id)));
        }
      } else if (b.status == 'active') {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => AgentListingScreen(listingId: b.listingId)));
      }
      ref.invalidate(myBidsProvider);
    }

    return AppCard(
      margin: const EdgeInsets.only(bottom: 12),
      borderColor: color.withValues(alpha: .4),
      onTap: b.status == 'closed' ? null : open,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('${context.tr('lot')} #${b.listingId.substring(0, 6).toUpperCase()}', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(width: 8),
          if (b.grade != null) GradeBadge(grade: b.grade),
          const Spacer(),
          StatusPill(context.tr(label), color: color, icon: icon),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('your_bid'), style: TextStyle(color: c.textSecondary, fontSize: 12)),
              Text('${rs(b.amount)} / 40 kg', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(munText(b.quantityKg), style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(dateTimeText(b.placedAt), style: TextStyle(color: c.textMuted, fontSize: 12)),
          ]),
        ]),
        if (b.status == 'active' && !b.isHighest) ...[
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44), backgroundColor: c.danger),
            onPressed: () async {
              await Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => PlaceBidScreen(listingId: b.listingId, outbid: true)));
              ref.invalidate(myBidsProvider);
            },
            icon: const Icon(Icons.trending_up, size: 20),
            label: Text(context.tr('raise_bid')),
          ),
        ],
        if (b.status == 'accepted') ...[
          const SizedBox(height: 10),
          Text(context.tr('open_deal_contacts'), style: TextStyle(color: c.success, fontWeight: FontWeight.w600)),
        ],
      ]),
    );
  }
}
