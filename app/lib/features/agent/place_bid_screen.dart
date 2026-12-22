import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/district_picker.dart';
import '../common/widgets.dart';
import 'freight_screen.dart';

/// Screen 17 (FR-21, FR-22, UC-12), and screen 19 when opened from an "outbid" alert: the live highest bid,
/// steppers, quick raises, and the agent's margin after freight. The database checks the rules again in one
/// locked step (SEC-04), so two agents can never both win.
class PlaceBidScreen extends ConsumerStatefulWidget {
  const PlaceBidScreen({super.key, this.listing, this.listingId, this.outbid = false})
      : assert(listing != null || listingId != null);
  final MarketListing? listing;
  final String? listingId;
  final bool outbid;
  @override
  ConsumerState<PlaceBidScreen> createState() => _PlaceBidScreenState();
}

class _PlaceBidScreenState extends ConsumerState<PlaceBidScreen> {
  late MarketListing? _l = widget.listing;
  late final String _id = widget.listing?.id ?? widget.listingId!;
  final _amount = TextEditingController();
  bool _gone = false;
  bool _busy = false;
  StreamSubscription? _sub;

  static const _step = 50;

  @override
  void initState() {
    super.initState();
    if (_l != null) _amount.text = '${_minAllowed(_l!)}';
    _refresh();
    _sub = ref.read(repoProvider).marketListingChanges(_id).listen((_) => _refresh(), onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  int get _inc => ((ref.read(appConfigProvider).valueOrNull?['min_bid_increment']) as num?)?.toInt() ?? 10;
  int get _max => ((ref.read(appConfigProvider).valueOrNull?['max_bid']) as num?)?.toInt() ?? 100000;

  int _minAllowed(MarketListing l) => l.highestBid == null ? l.minPrice : l.highestBid! + _inc;

  Future<void> _refresh() async {
    try {
      final l = await ref.read(repoProvider).marketListing(_id);
      if (!mounted) return;
      final before = _l?.highestBid;
      setState(() {
        _gone = l == null;
        _l = l;
        if (l != null && (_amount.text.isEmpty || (int.tryParse(_amount.text) ?? 0) < _minAllowed(l))) {
          _amount.text = '${_minAllowed(l)}';
        }
      });
      if (l != null && before != null && l.highestBid != before) {
        showInfo(context, context.tr('highest_changed', {'amount': rs(l.highestBid)}));
      }
    } catch (_) {}
  }

  int get _value => int.tryParse(_amount.text.trim()) ?? 0;

  void _set(int v) => setState(() => _amount.text = '${v.clamp(0, _max)}');

  Future<void> _place() async {
    final l = _l!;
    final v = _value;
    if (v < _minAllowed(l)) return showInfo(context, context.tr('bid_min_is', {'amount': rs(_minAllowed(l))}));
    if (v > _max) return showInfo(context, context.tr('err_BID_TOO_HIGH'));
    final ok = await confirm(context,
        title: context.tr('confirm_bid_title'),
        body: context.tr('confirm_bid_body', {'amount': rs(v), 'total': rs((v * l.quantityKg / 40).round())}),
        ok: context.tr('place_bid'),
        icon: Icons.gavel);
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(repoProvider).placeBid(l.id, v);
      ref.invalidate(myBidsProvider);
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => BidPlacedScreen(listing: l, amount: v)));
    } catch (e) {
      if (mounted) showError(context, e);
      _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final l = _l;
    if (_gone) {
      return Scaffold(
        appBar: AppBar(),
        body: EmptyView(icon: Icons.lock_clock, title: context.tr('listing_not_active'), text: context.tr('listing_not_active_body')),
      );
    }
    if (l == null) return Scaffold(appBar: AppBar(), body: const Loading());
    final min = _minAllowed(l);
    final freight = ref.watch(freightPer40Provider(l.id));
    final resale = ref.watch(resalePriceProvider);
    final myBid = ref.watch(myBidsProvider).valueOrNull?.where((b) => b.listingId == l.id).firstOrNull;
    final v = _value;
    final margin = (freight != null && resale != null) ? (resale - v - freight) * l.quantityKg / 40 : null;

    return Scaffold(
      appBar: AppBar(title: Text(context.tr(widget.outbid ? 'outbid_title' : 'place_bid'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        if (widget.outbid || (myBid != null && !myBid.isHighest && myBid.status == 'active'))
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: InfoBanner(
              title: context.tr('outbid_title'),
              text: context.tr('outbid_body', {'mine': rs(myBid?.amount), 'top': rs(l.highestBid)}),
              icon: Icons.trending_up,
              color: c.danger,
            ),
          ),
        AppCard(
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${context.tr('maize_corn')} · ${munText(l.quantityKg)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('${districtLabel(context, l.district)} · ${transportText(context, l.transportTerms)}', style: TextStyle(color: c.textSecondary, fontSize: 13)),
              ]),
            ),
            GradeBadge(grade: l.grade, score: l.qualityScore),
          ]),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: StatTile(value: rs(l.minPrice), label: context.tr('reserve_price'))),
          const SizedBox(width: 10),
          Expanded(
            child: StatTile(
                value: l.highestBid == null ? '—' : rs(l.highestBid),
                label: context.tr('current_highest_bid'),
                color: c.success),
          ),
        ]),
        SectionTitle(context.tr('your_bid_per_40')),
        AppCard(
          child: Column(children: [
            Row(children: [
              _stepBtn(context, Icons.remove, v - _step >= min ? () => _set(v - _step) : null),
              Expanded(
                child: TextField(
                  controller: _amount,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                  style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800),
                  decoration: const InputDecoration(
                      prefixText: 'Rs ', border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none,
                      filled: false),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              _stepBtn(context, Icons.add, () => _set(v + _step)),
            ]),
            Text(context.tr('min_next_bid', {'amount': rs(min)}),
                style: TextStyle(color: v < min ? c.danger : c.textSecondary, fontSize: 13)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, children: [
              for (final add in const [50, 100, 500])
                ActionChip(
                  label: Text('+$add'),
                  onPressed: () => _set(math.max((l.highestBid ?? l.minPrice) + add, min)),
                ),
              ActionChip(label: Text(context.tr('minimum')), onPressed: () => _set(min)),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
        AppCard(
          child: Column(children: [
            KeyValue(context.tr('lot_value_at_bid'), rs((v * l.quantityKg / 40).round()), bold: true),
            if (margin != null)
              KeyValue(context.tr('your_margin'), rs(margin.round()), valueColor: margin >= 0 ? c.success : c.danger, bold: true),
          ]),
        ),
        if (margin == null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => FreightScreen(listing: l))),
              icon: const Icon(Icons.local_shipping_outlined, size: 18),
              label: Text(context.tr('add_freight_for_margin')),
            ),
          ),
        const SizedBox(height: 12),
        Row(children: [
          Icon(Icons.visibility_off_outlined, size: 16, color: c.textMuted),
          const SizedBox(width: 6),
          Expanded(child: Text(context.tr('bid_hint_short'), style: TextStyle(color: c.textMuted, fontSize: 12))),
        ]),
      ]),
      bottomNavigationBar: BottomActions(children: [
        FilledButton.icon(
          onPressed: _busy || v < min ? null : _place,
          icon: const Icon(Icons.gavel),
          label: Text('${context.tr('place_bid')} · ${rs(v)}'),
        ),
      ]),
    );
  }

  Widget _stepBtn(BuildContext context, IconData icon, VoidCallback? onTap) => Material(
        color: context.c.elevated,
        shape: const CircleBorder(),
        child: IconButton(onPressed: onTap, icon: Icon(icon), iconSize: 28),
      );
}

/// Screen 18: the bid is in.
class BidPlacedScreen extends StatelessWidget {
  const BidPlacedScreen({super.key, required this.listing, required this.amount});
  final MarketListing listing;
  final int amount;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Scaffold(
      appBar: AppBar(automaticallyImplyLeading: false),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        const SizedBox(height: 16),
        Center(child: IconCircle(icon: Icons.check_circle, color: c.success, size: 104)),
        const SizedBox(height: 20),
        Text(context.tr('bid_placed'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(context.tr('bid_placed_body'), textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary, height: 1.4)),
        const SizedBox(height: 24),
        AppCard(
          child: Column(children: [
            KeyValue(context.tr('your_bid'), '${rs(amount)} / 40 kg', bold: true, valueColor: c.success),
            KeyValue(context.tr('quantity'), qtyText(listing.quantityKg)),
            KeyValue(context.tr('lot_value_at_bid'), rs((amount * listing.quantityKg / 40).round())),
            KeyValue(context.tr('status'), context.tr('highest_now')),
          ]),
        ),
        const SizedBox(height: 16),
        InfoBanner(text: context.tr('bid_next_steps'), icon: Icons.notifications_active_outlined),
      ]),
      bottomNavigationBar: BottomActions(children: [
        FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.tr('done'))),
      ]),
    );
  }
}
