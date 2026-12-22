import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/routing.dart';
import '../../core/theme.dart';
import '../../core/validators.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';
import 'nearby_state.dart';

/// Screen 16 (FR-20, UC-11): road distance from the phone to the listing's rough place (OpenRouteService,
/// or 1.3 x the straight line), the agent's own rate per km, truck size and labour -> freight per 40 kg and
/// the highest bid that still breaks even at the agent's resale price.
class FreightScreen extends ConsumerStatefulWidget {
  const FreightScreen({super.key, required this.listing});
  final MarketListing listing;
  @override
  ConsumerState<FreightScreen> createState() => _FreightScreenState();
}

class _FreightScreenState extends ConsumerState<FreightScreen> {
  RoadDistance? _road;
  Object? _error;
  late final FreightPrefs _fp = ref.read(freightPrefsProvider);
  late final _km = TextEditingController();
  late final _rate = TextEditingController(text: _fp.ratePerKm.round().toString());
  late final _labour = TextEditingController(text: _fp.labour.round().toString());
  late final _resale = TextEditingController(
      text: (ref.read(resalePriceProvider) ?? ref.read(latestRateProvider).valueOrNull?.high)?.round().toString() ?? '');
  late double _truck = _fp.truckKg;
  late bool _return = _fp.returnTrip;

  static const _trucks = <(String, double)>[
    ('truck_shehzore', 2000),
    ('truck_mazda', 5000),
    ('truck_10w', 15000),
    ('truck_22w', 30000),
  ];

  @override
  void initState() {
    super.initState();
    _measure();
  }

  Future<void> _measure() async {
    setState(() {
      _error = null;
      _road = null;
    });
    try {
      final pos = await ref.read(agentPositionProvider.future);
      final d = await ref.read(repoProvider).roadDistanceTo(widget.listing.id, pos.latitude, pos.longitude);
      if (!mounted) return;
      setState(() {
        _road = d;
        _km.text = d.km.toStringAsFixed(1);
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  double? _num(TextEditingController t, double min, double max) => Validators.decimal(t.text, min: min, max: max);

  /// The calculation, or null while a number is missing or out of range.
  Freight? get _freight {
    final km = _num(_km, 0.1, 1500), rate = _num(_rate, 10, 2000);
    final labour = _labour.text.trim().isEmpty ? 0.0 : _num(_labour, 0, 1000000);
    final resale = _resale.text.trim().isEmpty ? null : _num(_resale, 100, 100000);
    if (km == null || rate == null || labour == null) return null;
    if (_resale.text.trim().isNotEmpty && resale == null) return null;
    return Freight(
      distanceKm: km,
      ratePerKm: rate,
      truckCapacityKg: _truck,
      quantityKg: widget.listing.quantityKg,
      labour: labour,
      resalePer40kg: resale,
      returnTrip: _return,
    );
  }

  Future<void> _save() async {
    final f = _freight;
    if (f == null) return showInfo(context, context.tr('freight_invalid'));
    await _fp.save(rate: f.ratePerKm, truck: _truck, labour: f.labour, returnTrip: _return);
    if (f.resalePer40kg != null) {
      await ref.read(prefsProvider).setDouble('resale_price', f.resalePer40kg!);
      ref.read(resalePriceProvider.notifier).state = f.resalePer40kg;
    }
    ref.read(freightPer40Provider(widget.listing.id).notifier).state = f.per40kg;
    if (mounted) Navigator.of(context).pop();
  }

  Widget _numField(TextEditingController t, String label, {String? suffix, String? prefix, IconData? icon}) => TextField(
        controller: t,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')), LengthLimitingTextInputFormatter(8)],
        decoration: InputDecoration(labelText: label, suffixText: suffix, prefixText: prefix, prefixIcon: icon == null ? null : Icon(icon)),
        onChanged: (_) => setState(() {}),
      );

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final f = _freight;
    final l = widget.listing;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('freight_calculator'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        AppCard(
          child: Row(children: [
            IconCircle(icon: Icons.route, color: c.primary),
            const SizedBox(width: 12),
            Expanded(
              child: _error != null
                  ? Text(errorText(context, _error!), style: TextStyle(color: c.danger))
                  : _road == null
                      ? Row(children: [
                          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                          const SizedBox(width: 10),
                          Text(context.tr('measuring_road')),
                        ])
                      : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(context.tr('road_distance_km', {'km': _road!.km.toStringAsFixed(1)}),
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                          Text(
                            _road!.approximate
                                ? context.tr('distance_estimated')
                                : context.tr('distance_ors', {'min': (_road!.minutes ?? 0).round()}),
                            style: TextStyle(color: _road!.approximate ? c.warning : c.textSecondary, fontSize: 12),
                          ),
                        ]),
            ),
            IconButton(onPressed: _measure, icon: const Icon(Icons.refresh)),
          ]),
        ),
        const SizedBox(height: 6),
        Text(context.tr('rough_place_note'), style: TextStyle(color: c.textMuted, fontSize: 12)),
        SectionTitle(context.tr('your_costs')),
        _numField(_km, context.tr('distance_one_way'), suffix: 'km', icon: Icons.straighten),
        const SizedBox(height: 12),
        _numField(_rate, context.tr('diesel_cost_per_km'), prefix: 'Rs ', suffix: '/ km', icon: Icons.local_gas_station_outlined),
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            title: Text(context.tr('more_options'), style: TextStyle(color: c.primary, fontWeight: FontWeight.w600)),
            subtitle: Text('${context.tr(_trucks.firstWhere((t) => t.$2 == _truck, orElse: () => _trucks[1]).$1)} · '
                '${context.tr('labour_loading')} ${rs(_num(_labour, 0, 1000000) ?? 0)}', style: TextStyle(color: c.textSecondary, fontSize: 12)),
            children: [
        const SizedBox(height: 12),
        _numField(_labour, context.tr('labour_loading'), prefix: 'Rs ', icon: Icons.engineering_outlined),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _return,
          onChanged: (v) => setState(() => _return = v),
          title: Text(context.tr('count_return_trip')),
        ),
        SectionTitle(context.tr('truck_capacity')),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final t in _trucks)
            ChoiceChip(
              label: Text('${context.tr(t.$1)} · ${munText(t.$2)}'),
              selected: _truck == t.$2,
              onSelected: (_) => setState(() => _truck = t.$2),
            ),
        ]),
            ],
          ),
        ),
        SectionTitle(context.tr('resale_price')),
        _numField(_resale, context.tr('resale_price_hint'), prefix: 'Rs ', suffix: '/ 40 kg', icon: Icons.sell_outlined),
        const SizedBox(height: 16),
        if (f != null)
          AppCard(
            borderColor: c.primary.withValues(alpha: .5),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              KeyValue(context.tr('lot_size'), qtyText(l.quantityKg)),
              KeyValue(context.tr('trips_needed'), '${f.trips}'),
              KeyValue(context.tr('total_freight'), rs(f.total.round())),
              const Divider(height: 20),
              KeyValue(context.tr('freight_per_40'), rs(f.per40kg.round()), bold: true, valueColor: c.warning),
              if (f.breakEvenBid != null) ...[
                KeyValue(context.tr('break_even_bid'), rs(f.breakEvenBid!.round()), bold: true,
                    valueColor: f.breakEvenBid! >= l.minPrice ? c.success : c.danger),
                const SizedBox(height: 4),
                Text(
                  f.breakEvenBid! >= l.minPrice
                      ? context.tr('break_even_ok', {'reserve': rs(l.minPrice)})
                      : context.tr('break_even_below_reserve', {'reserve': rs(l.minPrice)}),
                  style: TextStyle(color: c.textSecondary, fontSize: 13),
                ),
              ],
            ]),
          ),
      ]),
      bottomNavigationBar: BottomActions(children: [
        FilledButton.icon(onPressed: f == null ? null : _save, icon: const Icon(Icons.check), label: Text(context.tr('use_this_freight'))),
      ]),
    );
  }
}
