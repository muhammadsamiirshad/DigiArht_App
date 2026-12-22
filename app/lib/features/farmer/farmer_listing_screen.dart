import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';
import '../deals/deal_screen.dart';
import 'capture_screen.dart';
import 'grading_screen.dart';
import 'result_cards.dart';
import 'my_listings_tab.dart' show listingStatusColor;

/// Screen 35 and the farmer's view of any own listing.
/// Draft -> photos, price, publish. Active -> live bids without refreshing (FR-14), accept one (FR-15, screen 36),
/// withdraw (FR-16), change transport terms. In fulfilment / completed -> the deal (screen 37).
class FarmerListingScreen extends ConsumerStatefulWidget {
  const FarmerListingScreen({super.key, required this.listingId});
  final String listingId;
  @override
  ConsumerState<FarmerListingScreen> createState() => _FarmerListingScreenState();
}

class _FarmerListingScreenState extends ConsumerState<FarmerListingScreen> {
  Listing? _listing;
  List<FarmerBid> _bids = [];
  PriceEstimate? _price;
  List<String> _photoUrls = [];
  Object? _error;
  bool _busy = false;
  StreamSubscription? _bidSub, _listingSub;

  @override
  void initState() {
    super.initState();
    _load();
    final repo = ref.read(repoProvider);
    // live: any change to this listing or its bids reloads (FR-14, NFR-03)
    _bidSub = repo.bidChanges(widget.listingId).listen((_) => _loadBids(), onError: (_) {});
    _listingSub = repo.listingChanges(widget.listingId).listen((_) => _load(quiet: true), onError: (_) {});
  }

  @override
  void dispose() {
    _bidSub?.cancel();
    _listingSub?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    final repo = ref.read(repoProvider);
    try {
      final l = await repo.listing(widget.listingId);
      PriceEstimate? price;
      var urls = _photoUrls;
      if (l.isGraded) {
        price = await repo.latestPriceEstimate(l.id);
        if (urls.isEmpty) {
          try {
            urls = await repo.listingPhotoUrls(l.id);
          } catch (_) {}
        }
      }
      if (!mounted) return;
      setState(() {
        _listing = l;
        _price = price;
        _photoUrls = urls;
        _error = null;
      });
      if (l.status == ListingStatus.active) _loadBids();
    } catch (e) {
      if (mounted && !quiet) setState(() => _error = e);
    }
  }

  Future<void> _loadBids() async {
    try {
      final b = await ref.read(repoProvider).bidsOnMyListing(widget.listingId);
      if (mounted) setState(() => _bids = b);
    } catch (_) {}
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    ref.invalidate(myListingsProvider);
  }

  Future<void> _takePhotos() async {
    final nav = Navigator.of(context);
    var photos = await DraftPhotos.load(widget.listingId);
    photos ??= await nav.push(MaterialPageRoute<List<CapturedPhoto>>(
        builder: (_) => CaptureScreen(listingId: widget.listingId)));
    if (photos == null || !mounted) return;
    await nav.push(MaterialPageRoute(builder: (_) => GradingScreen(listingId: widget.listingId, photos: photos!)));
    _load();
  }

  Future<void> _accept(FarmerBid b) async {
    final l = _listing!;
    final ok = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => AcceptBidScreen(listing: l, bid: b)));
    if (ok != true || !mounted) return;
    await _run(() async {
      final r = await ref.read(repoProvider).acceptBid(widget.listingId, b.id);
      if (!mounted) return;
      showSuccess(context, context.tr('deal_locked'));
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => DealScreen(dealId: r['deal_id'] as String)));
      _load();
    });
  }

  Future<void> _withdraw() async {
    final ok = await confirm(context,
        title: context.tr('withdraw_title'), body: context.tr('withdraw_body'), danger: true, icon: Icons.remove_circle_outline);
    if (!ok) return;
    await _run(() async {
      await ref.read(repoProvider).withdraw(widget.listingId);
      await _load();
    });
  }

  Future<void> _deleteDraft() async {
    final ok = await confirm(context,
        title: context.tr('delete_draft'), body: context.tr('delete_draft_body'), danger: true, icon: Icons.delete_outline);
    if (!ok) return;
    await _run(() async {
      await ref.read(repoProvider).deleteDraft(widget.listingId);
      await DraftPhotos.clear(widget.listingId);
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> _publish() => _run(() async {
        await ref.read(repoProvider).publish(widget.listingId);
        await _load();
        if (mounted) showSuccess(context, context.tr('listing_published'));
      });

  Future<void> _openDeal() async {
    final d = await ref.read(repoProvider).dealForListing(widget.listingId);
    if (d == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => DealScreen(dealId: d.id)));
    _load();
  }

  Future<void> _editTransport(Listing l) async {
    final next = l.transportTerms == 'buyer_collects' ? 'farmer_delivers' : 'buyer_collects';
    final ok = await confirm(context,
        title: context.tr('edit_transport_terms'),
        body: context.tr('change_transport_to', {'terms': transportText(context, next)}),
        icon: Icons.local_shipping_outlined);
    if (!ok) return;
    await _run(() async {
      await ref.read(repoProvider).updateTransportTerms(l.id, next);
      await _load();
    });
  }

  Future<void> _reprice() => _run(() async {
        final p = await ref.read(repoProvider).priceListing(widget.listingId);
        if (mounted) setState(() => _price = p);
      });

  @override
  Widget build(BuildContext context) {
    final l = _listing;
    final active = l?.status == ListingStatus.active;
    final details = l == null
        ? const <Widget>[]
        : <Widget>[
            _header(context, l),
            const SizedBox(height: 12),
            if (l.isGraded) GradeCard(grade: l.grade, qualityScore: l.qualityScore, flags: l.flags),
            if (_photoUrls.isNotEmpty) _photos(),
            if (_price != null) ...[
              const SizedBox(height: 12),
              PriceCard(price: _price!),
              if (_price!.outlook != null) ...[const SizedBox(height: 10), OutlookCard(outlook: _price!.outlook!)],
            ],
            if (l.isGraded) ...[const SizedBox(height: 12), GradeNotes(notes: _price?.notes ?? const [])],
          ];
    return Scaffold(
      appBar: AppBar(
        title: Text(l == null ? context.tr('listing') : '${context.tr('maize_corn')} · ${munText(l.quantityKg)}'),
        actions: [
          if (l != null && active)
            PopupMenuButton<String>(
              onSelected: (v) => switch (v) {
                'transport' => _editTransport(l),
                'price' => _reprice(),
                _ => _withdraw(),
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'transport', child: Text(context.tr('edit_transport_terms'))),
                if (_price == null || l.priceIsStale) PopupMenuItem(value: 'price', child: Text(context.tr('update_price'))),
                PopupMenuItem(value: 'withdraw', child: Text(context.tr('withdraw'), style: TextStyle(color: context.c.danger))),
              ],
            ),
        ],
      ),
      body: _error != null
          ? ErrorView(error: _error!, onRetry: _load)
          : l == null
              ? const SkeletonList(count: 3)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
                    if (active) ...[
                      _bidHero(context, l),
                      ..._bidList(context),
                      const SizedBox(height: 8),
                      Theme(
                        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                          title: Text(context.tr('listing_details'),
                              style: TextStyle(color: context.c.primary, fontWeight: FontWeight.w600)),
                          children: details,
                        ),
                      ),
                    ] else ...[
                      ...details,
                      const SizedBox(height: 12),
                      ..._actions(context, l),
                    ],
                  ]),
                ),
    );
  }

  Widget _header(BuildContext context, Listing l) {
    final c = context.c;
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          StatusPill(statusText(context, l.status), color: listingStatusColor(context, l.status),
              icon: l.status == ListingStatus.active ? Icons.circle : null),
          const Spacer(),
          Text(dateText(l.createdAt), style: TextStyle(color: c.textMuted, fontSize: 12)),
        ]),
        const SizedBox(height: 12),
        Text(context.tr('maize_corn'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        KeyValue(context.tr('quantity'), qtyText(l.quantityKg)),
        KeyValue(context.tr('reserve_price'), '${rs(l.minPrice)} / 40 kg'),
        KeyValue(context.tr('transport_terms'), transportText(context, l.transportTerms)),
        if (l.locationLabel != null) KeyValue(context.tr('landmark'), l.locationLabel!),
        if (l.notes != null) KeyValue(context.tr('notes'), l.notes!),
      ]),
    );
  }

  Widget _bidHero(BuildContext context, Listing l) {
    final c = context.c;
    final top = _bids.isEmpty ? null : _bids.first.amount;
    return AppCard(
      borderColor: c.success.withValues(alpha: .5),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: c.success, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Text(context.tr('live_auction'), style: TextStyle(color: c.success, fontWeight: FontWeight.w700)),
          const Spacer(),
          Text(context.tr('n_bids', {'n': _bids.length}), style: TextStyle(color: c.textSecondary)),
        ]),
        const SizedBox(height: 10),
        Text(context.tr('current_highest_bid'), style: TextStyle(color: c.textSecondary, fontSize: 13)),
        MoneyText(top, size: 30, color: top == null ? c.textMuted : c.success),
        if (top != null) ...[
          const SizedBox(height: 4),
          Text(context.tr('lot_value', {'amount': rs((top * l.quantityKg / 40).round())}),
              style: TextStyle(color: c.textSecondary)),
          if (top >= l.minPrice)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: StatusPill(context.tr('above_reserve'), color: c.success, icon: Icons.trending_up),
            ),
        ],
      ]),
    );
  }

  List<Widget> _bidList(BuildContext context) {
    final c = context.c;
    return [
      SectionTitle(context.tr('live_bids'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.circle, size: 8, color: c.success),
            const SizedBox(width: 4),
            Text(context.tr('live'), style: TextStyle(fontSize: 12, color: c.success)),
          ])),
      if (_bids.isEmpty)
        AppCard(
          child: Row(children: [
            Icon(Icons.hourglass_empty, color: c.textMuted),
            const SizedBox(width: 12),
            Expanded(child: Text(context.tr('no_bids_yet'), style: TextStyle(color: c.textSecondary))),
          ]),
        )
      else
        for (var i = 0; i < _bids.length; i++)
          AppCard(
            margin: const EdgeInsets.only(bottom: 10),
            borderColor: i == 0 ? c.success.withValues(alpha: .6) : null,
            child: Row(children: [
              Avatar(name: _bids[i].label.replaceAll('Agent ', 'A '), size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(
                      child: Text(context.tr('anonymous_agent', {'label': _bids[i].label}),
                          overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                    if (i == 0) ...[const SizedBox(width: 6), StatusPill(context.tr('highest'), color: c.success)],
                  ]),
                  const SizedBox(height: 2),
                  Text(
                    '★ ${_bids[i].rating.toStringAsFixed(1)} · ${context.tr('deals_done', {'n': _bids[i].completed})}'
                    '${_bids[i].failed > 0 ? ' · ${context.tr('deals_failed', {'n': _bids[i].failed})}' : ''}',
                    style: TextStyle(color: c.textSecondary, fontSize: 12),
                  ),
                  Text(timeText(_bids[i].placedAt), style: TextStyle(color: c.textMuted, fontSize: 12)),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(rs(_bids[i].amount), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                const SizedBox(height: 6),
                SizedBox(
                  height: 36,
                  child: FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(84, 36), backgroundColor: c.success,
                        padding: const EdgeInsets.symmetric(horizontal: 14)),
                    onPressed: _busy ? null : () => _accept(_bids[i]),
                    child: Text(context.tr('accept')),
                  ),
                ),
              ]),
            ]),
          ),
    ];
  }

  Widget _photos() => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: SizedBox(
          height: 92,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final u in _photoUrls)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.network(u, width: 92, height: 92, cacheWidth: 276, fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                          width: 92, color: context.c.elevated, child: const Icon(Icons.image_not_supported))),
                ),
              ),
          ]),
        ),
      );

  List<Widget> _actions(BuildContext context, Listing l) {
    final c = context.c;
    final priceButton = (_price == null || l.priceIsStale)
        ? OutlinedButton.icon(
            onPressed: _busy ? null : _reprice,
            icon: const Icon(Icons.refresh),
            label: Text(context.tr(_price == null ? 'get_price' : 'update_price')))
        : null;
    switch (l.status) {
      case ListingStatus.draft:
        return [
          if (!l.isGraded) ...[
            InfoBanner(text: context.tr('draft_needs_photos'), icon: Icons.photo_camera_outlined, color: c.warning),
            const SizedBox(height: 12),
            FilledButton.icon(onPressed: _busy ? null : _takePhotos, icon: const Icon(Icons.camera_alt),
                label: Text(context.tr('take_photos'))),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: _busy ? null : _deleteDraft, child: Text(context.tr('delete_draft'))),
          ] else ...[
            if (priceButton != null) ...[priceButton, const SizedBox(height: 8)],
            FilledButton.icon(onPressed: _busy || _price == null ? null : _publish, icon: const Icon(Icons.campaign_outlined),
                label: Text(context.tr('publish_listing'))),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: _busy ? null : _withdraw, child: Text(context.tr('withdraw'))),
          ],
        ];
      case ListingStatus.active:
        return [
          if (priceButton != null) ...[priceButton, const SizedBox(height: 8)],
          OutlinedButton.icon(onPressed: _busy ? null : () => _editTransport(l),
              icon: const Icon(Icons.local_shipping_outlined), label: Text(context.tr('edit_transport_terms'))),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: c.danger),
            onPressed: _busy ? null : _withdraw,
            icon: const Icon(Icons.remove_circle_outline),
            label: Text(context.tr('withdraw')),
          ),
        ];
      case ListingStatus.inFulfilment:
      case ListingStatus.completed:
        return [
          FilledButton.icon(onPressed: _openDeal, icon: const Icon(Icons.handshake_outlined), label: Text(context.tr('open_deal'))),
        ];
      default:
        return [InfoBanner(text: context.tr('listing_closed_info'), color: c.textSecondary)];
    }
  }
}

/// Screen 36: what accepting a bid means, before it is final (FR-15, FR-23, FR-24).
class AcceptBidScreen extends ConsumerWidget {
  const AcceptBidScreen({super.key, required this.listing, required this.bid});
  final Listing listing;
  final FarmerBid bid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final hours = (ref.watch(appConfigProvider).valueOrNull?['fulfilment_window_hours'] as num?)?.toInt() ?? 48;
    final total = (bid.amount * listing.quantityKg / 40).round();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('confirm_deal'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        InfoBanner(
          title: context.tr('binding_title'),
          text: context.tr('binding_body'),
          icon: Icons.gavel,
          color: c.warning,
        ),
        const SizedBox(height: 12),
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Avatar(name: bid.label.replaceAll('Agent ', 'A '), size: 48),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(context.tr('anonymous_agent', {'label': bid.label}), style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('★ ${bid.rating.toStringAsFixed(1)} · ${context.tr('deals_done', {'n': bid.completed})}',
                      style: TextStyle(color: c.textSecondary)),
                ]),
              ),
            ]),
            const SizedBox(height: 10),
            InfoBanner(text: context.tr('identity_unlocks'), icon: Icons.lock_open, color: c.primary),
          ]),
        ),
        const SizedBox(height: 12),
        AppCard(
          child: Column(children: [
            KeyValue(context.tr('agreed_rate'), '${rs(bid.amount)} / 40 kg'),
            KeyValue(context.tr('quantity'), qtyText(listing.quantityKg)),
            const Divider(height: 20),
            KeyValue(context.tr('total_value'), rs(total), bold: true, valueColor: c.success),
          ]),
        ),
        const SizedBox(height: 12),
        AppCard(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconCircle(icon: Icons.timer_outlined, color: c.warning),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('window_title', {'h': hours}), style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(context.tr('window_body'), style: TextStyle(color: c.textSecondary, height: 1.35)),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        InfoBanner(text: context.tr('ghosting_guarantee'), icon: Icons.shield_outlined, color: c.success),
      ]),
      bottomNavigationBar: BottomActions(children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: c.success),
          onPressed: () => Navigator.of(context).pop(true),
          icon: const Icon(Icons.lock_outline),
          label: Text(context.tr('accept_lock_deal')),
        ),
        OutlinedButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.tr('back_to_auction'))),
      ]),
    );
  }
}
