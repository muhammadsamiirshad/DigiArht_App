import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';
import '../notifications/notifications_screen.dart';
import 'farmer_listing_screen.dart';
import 'price_insights_screen.dart';

/// Screen 29, kept simple: one big action (sell my corn), today's rate, and "my corn" as plain sentences.
class FarmerHomeTab extends ConsumerWidget {
  const FarmerHomeTab({super.key, required this.onCreate, required this.onSeeListings});
  final VoidCallback onCreate;
  final VoidCallback onSeeListings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final profile = ref.watch(profileProvider).valueOrNull;
    final listings = ref.watch(myListingsProvider);
    final rate = ref.watch(latestRateProvider).valueOrNull;

    Future<void> refresh() async {
      ref.invalidate(myListingsProvider);
      ref.invalidate(latestRateProvider);
      await ref.read(myListingsProvider.future);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('salam_name', {'name': (profile?.fullName ?? '').split(' ').first})),
        actions: [
          NotificationBell(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsScreen()))),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          // 1. the one main action
          _SellButton(onTap: onCreate),
          const SizedBox(height: 16),
          // 2. today's rate in one line
          if (rate != null)
            AppCard(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PriceInsightsScreen())),
              child: Row(children: [
                IconCircle(icon: Icons.show_chart, color: c.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(context.tr('todays_mandi_rate'), style: TextStyle(color: c.textSecondary, fontSize: 13)),
                    Text('${rs(rate.low)} – ${number(rate.high)}',
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                    Text('${context.tr('per_40kg')} · ${rate.market}', style: TextStyle(color: c.textSecondary, fontSize: 13)),
                  ]),
                ),
                Icon(Icons.chevron_right, color: c.textMuted),
              ]),
            ),
          // 3. my corn, as sentences
          SectionTitle(context.tr('my_corn')),
          listings.when(
            loading: () => const SkeletonBox(height: 90, radius: 16),
            error: (e, _) => ErrorView(error: e, onRetry: refresh),
            data: (all) {
              final open = all
                  .where((l) => l.status == ListingStatus.active ||
                      l.status == ListingStatus.inFulfilment ||
                      l.status == ListingStatus.draft)
                  .toList();
              if (open.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(context.tr('no_corn_yet'),
                      textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary, fontSize: 16, height: 1.4)),
                );
              }
              return Column(children: [
                for (final l in open.take(5)) _CornRow(listing: l),
                if (open.length > 5)
                  TextButton(onPressed: onSeeListings, child: Text(context.tr('see_all'))),
              ]);
            },
          ),
        ]),
      ),
    );
  }
}

class _SellButton extends StatelessWidget {
  const _SellButton({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Material(
      color: c.primary,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.card),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 26),
          child: Row(children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: .2), shape: BoxShape.circle),
              child: const Icon(Icons.add_a_photo_outlined, color: Colors.white, size: 32),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('sell_my_corn'),
                    style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(context.tr('sell_my_corn_sub'),
                    style: TextStyle(color: Colors.white.withValues(alpha: .85), fontSize: 15)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// One listing as a sentence: what it is, what is happening, what to do.
class _CornRow extends ConsumerWidget {
  const _CornRow({required this.listing});
  final Listing listing;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final l = listing;
    final (icon, color, line) = switch (l.status) {
      ListingStatus.draft => (Icons.photo_camera_outlined, c.warning,
          context.tr(l.isGraded ? 'row_draft_publish' : 'row_draft_photos')),
      ListingStatus.inFulfilment => (Icons.handshake_outlined, c.primary, context.tr('row_deal')),
      _ => l.bidCount == 0
          ? (Icons.hourglass_empty, c.textSecondary, context.tr('row_waiting'))
          : (Icons.gavel, c.success, context.tr('row_best_bid', {'n': l.bidCount, 'amount': rs(l.highestBid)})),
    };
    return AppCard(
      margin: const EdgeInsets.only(bottom: 10),
      borderColor: l.status == ListingStatus.active && l.bidCount > 0 ? c.success.withValues(alpha: .6) : null,
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FarmerListingScreen(listingId: l.id)));
        ref.invalidate(myListingsProvider);
      },
      child: Row(children: [
        IconCircle(icon: icon, color: color, size: 48),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(
                child: Text('${context.tr('maize_corn')} · ${munText(l.quantityKg)}',
                    overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
              if (l.isGraded) ...[const SizedBox(width: 8), GradeBadge(grade: l.grade, demo: l.flags.demo)],
            ]),
            const SizedBox(height: 2),
            Text(line, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
          ]),
        ),
        Icon(Icons.chevron_right, color: c.textMuted),
      ]),
    );
  }
}
