import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/features.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/map_widgets.dart';
import '../common/widgets.dart';

Color dealStatusColor(BuildContext context, String s) => switch (s) {
      'in_fulfilment' => context.c.primary,
      'completed' => context.c.success,
      'failed' => context.c.danger,
      _ => context.c.warning,
    };

/// Screens 21 (agent) and 37 (farmer): a deal after a bid is accepted. Contact details (FR-23), the
/// fulfilment window counting down (FR-24), confirm completion (FR-25, screen 22), and for the farmer:
/// report that the agent did not come (FR-26).
class DealScreen extends ConsumerStatefulWidget {
  const DealScreen({super.key, required this.dealId});
  final String dealId;
  @override
  ConsumerState<DealScreen> createState() => _DealScreenState();
}

class _DealScreenState extends ConsumerState<DealScreen> {
  Deal? _deal;
  Map<String, dynamic>? _contacts;
  Object? _error;
  bool _busy = false;
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = ref.read(repoProvider).dealChanges(widget.dealId).listen((_) => _load(), onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final repo = ref.read(repoProvider);
    try {
      final d = await repo.deal(widget.dealId);
      final c = await repo.dealContacts(widget.dealId);
      if (mounted) {
        setState(() {
          _deal = d;
          _contacts = c;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
      await _load();
      ref.invalidate(myDealsProvider);
      ref.invalidate(myListingsProvider);
      ref.invalidate(myBidsProvider);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmDone() async {
    final d = _deal!;
    final ok = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => ConfirmFulfilmentScreen(deal: d, contacts: _contacts)));
    if (ok == true) {
      await _run(() => ref.read(repoProvider).confirmDeal(widget.dealId));
      if (mounted) showSuccess(context, context.tr('confirmed_thanks'));
    }
  }

  Future<void> _reportFailed() async {
    final reason = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _ReportSheet(),
    );
    if (reason == null) return;
    await _run(() => ref.read(repoProvider).reportNonFulfilment(widget.dealId, reason));
  }

  Future<void> _open(Uri uri) async {
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) showInfo(context, uri.toString());
  }

  @override
  Widget build(BuildContext context) {
    final d = _deal;
    final me = ref.read(supabaseProvider).auth.currentUser?.id;
    final isFarmer = d != null && me == d.farmerId;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr(isFarmer ? 'deal_fulfilment' : 'deal_accepted'))),
      body: _error != null
          ? ErrorView(error: _error!, onRetry: _load)
          : d == null
              ? const SkeletonList(count: 3)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
                    _statusCard(context, d),
                    const SizedBox(height: 12),
                    _moneyCard(context, d),
                    if (_contacts != null) ...[
                      const SizedBox(height: 12),
                      if (!isFarmer)
                        _contactCard(context, Map<String, dynamic>.from(_contacts!['farmer'] as Map), farmerSide: true)
                      else
                        _contactCard(context, Map<String, dynamic>.from(_contacts!['agent'] as Map), farmerSide: false),
                    ] else if (d.status != 'in_fulfilment' && d.status != 'completed') ...[
                      const SizedBox(height: 12),
                      InfoBanner(text: context.tr('contacts_closed'), icon: Icons.lock_outline, color: context.c.textSecondary),
                    ],
                    if (Features.dealCompletion) ...[
                      const SizedBox(height: 12),
                      _journey(context, d),
                    ],
                    if (d.reportReason != null) ...[
                      const SizedBox(height: 12),
                      InfoBanner(
                          title: context.tr('report_reason'), text: d.reportReason!, icon: Icons.report_outlined, color: context.c.danger),
                    ],
                  ]),
                ),
      bottomNavigationBar: d == null || !d.isOpen || !Features.dealCompletion
          ? null
          : BottomActions(children: [
              if ((isFarmer && !d.farmerConfirmed) || (!isFarmer && !d.agentConfirmed))
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: context.c.success),
                  onPressed: _busy ? null : _confirmDone,
                  icon: const Icon(Icons.verified_outlined),
                  label: Text(context.tr('mark_fulfilled')),
                )
              else
                InfoBanner(text: context.tr('waiting_other_side'), icon: Icons.hourglass_top, color: context.c.primary),
              if (isFarmer && !d.farmerConfirmed)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: context.c.danger),
                  onPressed: _busy ? null : _reportFailed,
                  icon: const Icon(Icons.report_outlined),
                  label: Text(context.tr('report_failed')),
                ),
            ]),
    );
  }

  Widget _statusCard(BuildContext context, Deal d) {
    final c = context.c;
    final col = dealStatusColor(context, d.status);
    return AppCard(
      borderColor: col.withValues(alpha: .5),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          StatusPill(context.tr('deal_status_${d.status}'), color: col),
          const Spacer(),
          Text('#${d.id.substring(0, 6).toUpperCase()}', style: TextStyle(color: c.textMuted, fontSize: 12)),
        ]),
        if (d.isOpen) ...[
          const SizedBox(height: 14),
          Text(context.tr('time_left_to_complete'), style: TextStyle(color: c.textSecondary, fontSize: 13)),
          const SizedBox(height: 4),
          Countdown(until: d.windowEndsAt, style: TextStyle(fontSize: 36, fontWeight: FontWeight.w800, color: c.warning)),
          Text(context.tr('window_closes', {'date': dateTimeText(d.windowEndsAt)}),
              style: TextStyle(color: c.textSecondary, fontSize: 13)),
        ] else ...[
          const SizedBox(height: 10),
          Text(context.tr('deal_status_${d.status}_body'), style: TextStyle(color: c.textSecondary, height: 1.35)),
        ],
      ]),
    );
  }

  Widget _moneyCard(BuildContext context, Deal d) {
    final c = context.c;
    return AppCard(
      child: Column(children: [
        KeyValue(context.tr('agreed_rate'), '${rs(d.price)} / 40 kg'),
        KeyValue(context.tr('quantity'), qtyText(d.quantityKg)),
        if (_contacts?['transport_terms'] != null)
          KeyValue(context.tr('transport_terms'), transportText(context, _contacts!['transport_terms'] as String)),
        const Divider(height: 20),
        KeyValue(context.tr('total_value'), rs((d.price * d.quantityKg / 40).round()), bold: true, valueColor: c.success),
        const SizedBox(height: 4),
        Text(context.tr('payment_offline_note'), style: TextStyle(color: c.textMuted, fontSize: 12)),
      ]),
    );
  }

  Widget _contactCard(BuildContext context, Map<String, dynamic> p, {required bool farmerSide}) {
    final c = context.c;
    final digits = pkPhoneDigits(p['phone'] as String?);
    final lat = (p['lat'] as num?)?.toDouble();
    final lng = (p['lng'] as num?)?.toDouble();
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.lock_open, size: 16, color: c.success),
          const SizedBox(width: 6),
          Text(context.tr(farmerSide ? 'farmer_contact_unlocked' : 'buyer_contact_unlocked'),
              style: TextStyle(color: c.success, fontWeight: FontWeight.w600, fontSize: 13)),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Avatar(name: p['name'] as String? ?? '?', size: 48),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p['name'] as String? ?? '-', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
              if (p['business_name'] != null)
                Text('${p['business_name']}${p['market_name'] == null ? '' : ' · ${p['market_name']}'}',
                    style: TextStyle(color: c.textSecondary)),
              if (p['rating'] != null)
                Text('★ ${(p['rating'] as num).toStringAsFixed(1)}', style: TextStyle(color: c.warning)),
              if (p['district'] != null) Text(p['district'] as String, style: TextStyle(color: c.textSecondary)),
              Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(phoneDisplay(p['phone'] as String?), style: TextStyle(color: c.textSecondary))),
            ]),
          ),
        ]),
        if (farmerSide && lat != null && lng != null) ...[
          const SizedBox(height: 12),
          MiniMap(lat: lat, lng: lng, height: 140),
          if (p['location_label'] != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(children: [
                Icon(Icons.place_outlined, size: 16, color: c.textSecondary),
                const SizedBox(width: 4),
                Expanded(child: Text(p['location_label'] as String, style: TextStyle(color: c.textSecondary))),
              ]),
            ),
        ],
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: c.success, minimumSize: const Size.fromHeight(46)),
              onPressed: digits == null ? null : () => _open(Uri(scheme: 'tel', path: '+$digits')),
              icon: const Icon(Icons.call, size: 20),
              label: Text(context.tr('call')),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
              onPressed: digits == null ? null : () => _open(Uri.parse('https://wa.me/$digits')),
              icon: const Icon(Icons.chat_outlined, size: 20),
              label: const Text('WhatsApp'),
            ),
          ),
        ]),
        if (farmerSide && lat != null && lng != null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
            onPressed: () => _open(Uri.parse('geo:$lat,$lng?q=$lat,$lng')),
            icon: const Icon(Icons.directions, size: 20),
            label: Text(context.tr('directions')),
          ),
        ],
      ]),
    );
  }

  Widget _journey(BuildContext context, Deal d) {
    final c = context.c;
    Widget step(String title, bool done, {String? sub}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(done ? Icons.check_circle : Icons.radio_button_unchecked, color: done ? c.success : c.textMuted, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(fontWeight: FontWeight.w600, color: done ? c.text : c.textSecondary)),
                if (sub != null) Text(sub, style: TextStyle(color: c.textMuted, fontSize: 12)),
              ]),
            ),
          ]),
        );
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.tr('fulfilment_journey'), style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        step(context.tr('j_accepted'), true, sub: dateTimeText(d.createdAt)),
        step(context.tr('j_contacts'), _contacts != null || d.status == 'completed'),
        step(context.tr('j_farmer_confirmed'), d.farmerConfirmed),
        step(context.tr('j_agent_confirmed'), d.agentConfirmed),
        step(context.tr('j_completed'), d.status == 'completed'),
      ]),
    );
  }
}

/// Screen 22: a last look before confirming that the grain changed hands and was paid (FR-25).
class ConfirmFulfilmentScreen extends StatefulWidget {
  const ConfirmFulfilmentScreen({super.key, required this.deal, this.contacts});
  final Deal deal;
  final Map<String, dynamic>? contacts;
  @override
  State<ConfirmFulfilmentScreen> createState() => _ConfirmFulfilmentScreenState();
}

class _ConfirmFulfilmentScreenState extends State<ConfirmFulfilmentScreen> {
  bool _grain = false, _paid = false;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final d = widget.deal;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('confirm_fulfilment'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          child: Column(children: [
            KeyValue(context.tr('deal'), '${context.tr('maize_corn')} · ${qtyText(d.quantityKg)}'),
            KeyValue(context.tr('agreed_rate'), '${rs(d.price)} / 40 kg'),
            KeyValue(context.tr('total_value'), rs((d.price * d.quantityKg / 40).round()), bold: true, valueColor: c.success),
          ]),
        ),
        const SizedBox(height: 16),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            CheckboxListTile(
              value: _grain,
              onChanged: (v) => setState(() => _grain = v ?? false),
              title: Text(context.tr('check_grain_handed')),
            ),
            Divider(height: 1, color: c.border),
            CheckboxListTile(
              value: _paid,
              onChanged: (v) => setState(() => _paid = v ?? false),
              title: Text(context.tr('check_payment_done')),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        InfoBanner(text: context.tr('confirm_done_body'), icon: Icons.info_outline),
      ]),
      bottomNavigationBar: BottomActions(children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: c.success),
          onPressed: _grain && _paid ? () => Navigator.of(context).pop(true) : null,
          icon: const Icon(Icons.verified),
          label: Text(context.tr('mark_fulfilled')),
        ),
        Text(context.tr('once_confirmed_note'), textAlign: TextAlign.center, style: TextStyle(color: c.textMuted, fontSize: 12)),
      ]),
    );
  }
}

/// FR-26: the farmer reports that the agent did not complete the deal, with a reason.
class _ReportSheet extends StatefulWidget {
  const _ReportSheet();
  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  final _reason = TextEditingController();
  String? _preset;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final presets = [context.tr('reason_no_show'), context.tr('reason_no_payment'), context.tr('reason_changed_price')];
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          IconCircle(icon: Icons.report_outlined, color: c.danger, size: 48),
          const SizedBox(width: 12),
          Expanded(child: Text(context.tr('report_failed_title'), style: Theme.of(context).textTheme.titleLarge)),
        ]),
        const SizedBox(height: 12),
        Text(context.tr('report_failed_body'), style: TextStyle(color: c.textSecondary, height: 1.35)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final p in presets)
            ChoiceChip(
              label: Text(p),
              selected: _preset == p,
              onSelected: (_) => setState(() {
                _preset = p;
                _reason.text = p;
              }),
            ),
        ]),
        const SizedBox(height: 12),
        TextField(
          controller: _reason,
          maxLength: 300,
          maxLines: 2,
          decoration: InputDecoration(labelText: context.tr('report_reason')),
        ),
        const SizedBox(height: 8),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: c.danger),
          onPressed: () {
            if (_reason.text.trim().length < 3) return showInfo(context, context.tr('report_reason_needed'));
            Navigator.of(context).pop(_reason.text.trim());
          },
          child: Text(context.tr('report')),
        ),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.tr('cancel'))),
      ]),
    );
  }
}
