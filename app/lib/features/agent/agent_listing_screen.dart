import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/map_widgets.dart';
import '../common/district_picker.dart';
import '../common/widgets.dart';
import '../kyc/kyc_screens.dart';
import 'freight_screen.dart';
import 'penalty_screen.dart';
import 'place_bid_screen.dart';

/// Screen 15: an active listing as an agent sees it: grade, photos, quantity, reserve, the live highest bid
/// only (FR-22), rough place (PR-02), transport estimate (FR-20) and the way to bid (FR-21).
/// No farmer name or exact location until a bid is accepted (FR-23).
class AgentListingScreen extends ConsumerStatefulWidget {
  const AgentListingScreen({super.key, required this.listingId});
  final String listingId;
  @override
  ConsumerState<AgentListingScreen> createState() => _AgentListingScreenState();
}

class _AgentListingScreenState extends ConsumerState<AgentListingScreen> {
  MarketListing? _l;
  bool _gone = false;
  Object? _error;
  List<String> _photos = [];
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = ref.read(repoProvider).marketListingChanges(widget.listingId).listen((_) => _load(quiet: true), onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    final repo = ref.read(repoProvider);
    try {
      final l = await repo.marketListing(widget.listingId);
      var photos = _photos;
      if (l != null && photos.isEmpty) {
        try {
          photos = await repo.listingPhotoUrls(l.id);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _l = l;
        _gone = l == null;
        _photos = photos;
        _error = null;
      });
    } catch (e) {
      if (mounted && !quiet) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final l = _l;
    final myBids = ref.watch(myBidsProvider).valueOrNull?.where((b) => b.listingId == widget.listingId).toList() ?? const [];
    final mine = myBids.isEmpty ? null : myBids.first;
    final st = ref.watch(agentStatusProvider).valueOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(l == null ? context.tr('listing') : '${context.tr('lot')} #${l.id.substring(0, 6).toUpperCase()}')),
      body: _error != null
          ? ErrorView(error: _error!, onRetry: _load)
          : _gone
              ? EmptyView(icon: Icons.lock_clock, title: context.tr('listing_not_active'), text: context.tr('listing_not_active_body'))
              : l == null
                  ? const SkeletonList(count: 3)
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
                        if (_photos.isNotEmpty) _gallery(context),
                        AppCard(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(child: Text(context.tr('maize_corn'), style: Theme.of(context).textTheme.titleLarge)),
                              GradeBadge(grade: l.grade, score: l.qualityScore, big: true),
                            ]),
                            const SizedBox(height: 8),
                            KeyValue(context.tr('quantity'), qtyText(l.quantityKg)),
                            KeyValue(context.tr('reserve_price'), '${rs(l.minPrice)} / 40 kg'),
                            KeyValue(context.tr('transport_terms'), transportText(context, l.transportTerms)),
                            if (l.publishedAt != null) KeyValue(context.tr('listed'), dateTimeText(l.publishedAt!)),
                          ]),
                        ),
                        const SizedBox(height: 12),
                        AppCard(
                          borderColor: c.success.withValues(alpha: .5),
                          child: Row(children: [
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(context.tr('current_highest_bid'), style: TextStyle(color: c.textSecondary, fontSize: 13)),
                                MoneyText(l.highestBid, size: 26, color: l.highestBid == null ? c.textMuted : c.success),
                                Text(context.tr('n_bids_anonymous', {'n': l.bidCount}), style: TextStyle(color: c.textMuted, fontSize: 12)),
                              ]),
                            ),
                            if (mine != null)
                              StatusPill(context.tr(mine.isHighest ? 'you_lead' : 'outbid'),
                                  color: mine.isHighest ? c.success : c.danger,
                                  icon: mine.isHighest ? Icons.emoji_events_outlined : Icons.trending_down),
                          ]),
                        ),
                        if (l.priceLow != null || l.priceHigh != null) ...[
                          const SizedBox(height: 12),
                          AppCard(
                            child: Row(children: [
                              IconCircle(icon: Icons.price_check, color: c.primary),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(context.tr('fair_price_estimate'), style: TextStyle(color: c.textSecondary, fontSize: 13)),
                                  Text('${priceRangeText(context, l.priceLow, l.priceHigh)} / 40 kg',
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                                ]),
                              ),
                            ]),
                          ),
                        ],
                        SectionTitle(context.tr('location_approx')),
                        MiniMap(lat: l.lat, lng: l.lng, height: 150, zoom: 11, radiusM: 2000),
                        const SizedBox(height: 6),
                        Text(
                          '${districtLabel(context, l.district)}${l.distanceKm == null ? '' : ' · ${context.tr('km_away', {'km': l.distanceKm!.toStringAsFixed(1)})}'}',
                          style: TextStyle(color: c.textSecondary),
                        ),
                        const SizedBox(height: 4),
                        Text(context.tr('exact_after_deal'), style: TextStyle(color: c.textMuted, fontSize: 12)),
                        const SizedBox(height: 12),
                        AppCard(
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => FreightScreen(listing: l))),
                          child: Row(children: [
                            IconCircle(icon: Icons.local_shipping_outlined, color: c.warning),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(context.tr('freight_calculator'), style: const TextStyle(fontWeight: FontWeight.w600)),
                                Text(
                                  ref.watch(freightPer40Provider(l.id)) == null
                                      ? context.tr('freight_sub')
                                      : context.tr('freight_result_short',
                                          {'amount': rs(ref.watch(freightPer40Provider(l.id))!.round())}),
                                  style: TextStyle(color: c.textSecondary, fontSize: 13),
                                ),
                              ]),
                            ),
                            Icon(Icons.chevron_right, color: c.textMuted),
                          ]),
                        ),
                      ]),
                    ),
      bottomNavigationBar: l == null || _gone
          ? null
          : BottomActions(children: [
              if (st != null && st.isPenalised)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: c.danger),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PenaltyScreen())),
                  icon: const Icon(Icons.block),
                  label: Text(context.tr('bidding_banned')),
                )
              else if (st != null && !st.verified)
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const KycDocumentsScreen())),
                  icon: const Icon(Icons.badge_outlined),
                  label: Text(context.tr('verify_to_bid')),
                )
              else
                FilledButton.icon(
                  onPressed: () async {
                    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlaceBidScreen(listing: l)));
                    _load(quiet: true);
                    ref.invalidate(myBidsProvider);
                  },
                  icon: const Icon(Icons.gavel),
                  label: Text(context.tr(mine == null ? 'place_a_bid' : 'raise_bid')),
                ),
            ]),
    );
  }

  Widget _gallery(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SizedBox(
          height: 180,
          child: PageView(children: [
            for (final u in _photos)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  child: Image.network(u, cacheWidth: 1080, fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          Container(color: context.c.elevated, child: const Icon(Icons.image_not_supported))),
                ),
              ),
          ]),
        ),
      );
}
