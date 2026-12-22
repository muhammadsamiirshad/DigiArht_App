import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/format.dart';
import '../../core/location.dart';
import '../../core/theme.dart';
import '../../core/validators.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/map_widgets.dart';
import '../common/widgets.dart';
import 'capture_screen.dart';
import 'grading_screen.dart';

/// Screens 30-31 (UC-02 step 1, FR-05, FR-06): crop, quantity (entered in mun, saved in kg), delivery terms,
/// reserve price per 40 kg, GPS location and a landmark. The draft is saved before the photos (NFR-09),
/// then screen 32 (photos) and 33-34 (grade and price).
class CreateListingScreen extends ConsumerStatefulWidget {
  const CreateListingScreen({super.key});
  @override
  ConsumerState<CreateListingScreen> createState() => _CreateListingScreenState();
}

class _CreateListingScreenState extends ConsumerState<CreateListingScreen> {
  int _step = 1;
  final _mun = TextEditingController();
  final _price = TextEditingController();
  final _landmark = TextEditingController();
  String _transport = 'buyer_collects';
  Position? _pos;
  Object? _posError;
  bool _locating = false;
  bool _busy = false;

  static const _presets = [25, 50, 100, 200, 500];

  @override
  void initState() {
    super.initState();
    _locate();
  }

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _posError = null;
    });
    try {
      final p = await currentPosition();
      if (mounted) setState(() => _pos = p);
    } catch (e) {
      if (mounted) setState(() => _posError = e);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Quantity in mun (1 mun = 40 kg): at least 1, at most 25,000, one decimal place.
  double? get _munValue => Validators.decimal(_mun.text, min: 1, max: 25000, decimals: 1);

  /// The farmer's minimum price per 40 kg.
  int? get _priceValue => Validators.wholeNumber(_price.text, min: 100, max: 100000);

  void _next() {
    if (_munValue == null) return showInfo(context, context.tr('qty_invalid'));
    final rate = ref.read(latestRateProvider).valueOrNull;
    if (_price.text.isEmpty && rate != null) _price.text = '${rate.low}';   // a ready answer the farmer can keep
    setState(() => _step = 2);
  }

  Future<void> _save() async {
    final p = _priceValue;
    if (p == null) return showInfo(context, context.tr('price_invalid'));
    final landmark = Validators.optionalPlace(_landmark.text);
    if (landmark == null) return showInfo(context, context.tr('landmark_invalid'));
    if (_pos == null) return showInfo(context, context.tr('need_location'));
    setState(() => _busy = true);
    final nav = Navigator.of(context);
    try {
      final repo = ref.read(repoProvider);
      final id = await repo.createDraft(
        quantityKg: munToKg(_munValue!),
        minPrice: p,
        transportTerms: _transport,
        lat: _pos!.latitude,
        lng: _pos!.longitude,
        locationLabel: landmark.isEmpty ? null : landmark,
      );
      ref.invalidate(myListingsProvider);
      if (!mounted) return;
      final photos = await nav.push(MaterialPageRoute<List<CapturedPhoto>>(builder: (_) => CaptureScreen(listingId: id)));
      if (photos == null || !mounted) {
        if (mounted) showInfo(context, context.tr('draft_saved'));
        nav.pop();
        return;
      }
      await nav.pushReplacement(MaterialPageRoute(builder: (_) => GradingScreen(listingId: id, photos: photos)));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _step == 1,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => _step = 1);
        },
        child: Scaffold(
          appBar: AppBar(title: Text(context.tr('create_listing'))),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
            StepBar(step: _step, of: 3),
            const SizedBox(height: 16),
            if (_step == 1) ..._stepOne(context) else ..._stepTwo(context),
          ]),
          bottomNavigationBar: BottomActions(children: [
            if (_step == 1)
              FilledButton(onPressed: _next, child: Text(context.tr('next')))
            else
              FilledButton.icon(
                onPressed: _busy ? null : _save,
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(context.tr('save_take_photos')),
              ),
          ]),
        ),
      );

  List<Widget> _stepOne(BuildContext context) {
    final c = context.c;
    final kg = _munValue == null ? null : munToKg(_munValue!);
    return [
      SectionTitle(context.tr('how_much_q')),
      TextField(
        controller: _mun,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')), LengthLimitingTextInputFormatter(7)],
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        decoration: InputDecoration(
          suffixText: context.tr('mun'),
          helperText: kg == null ? context.tr('one_mun') : '= ${kgText(kg)}  ·  ${context.tr('one_mun')}',
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final p in _presets)
          ChoiceChip(
            label: Text('$p ${context.tr('mun')}', style: const TextStyle(fontSize: 16)),
            selected: _munValue == p,
            onSelected: (_) => setState(() => _mun.text = '$p'),
          ),
      ]),
      SectionTitle(context.tr('who_transports_q')),
      for (final t in const ['buyer_collects', 'farmer_delivers'])
        AppCard(
          margin: const EdgeInsets.only(bottom: 10),
          borderColor: _transport == t ? c.primary : null,
          onTap: () => setState(() => _transport = t),
          child: Row(children: [
            Icon(t == 'buyer_collects' ? Icons.agriculture : Icons.local_shipping_outlined,
                color: _transport == t ? c.primary : c.textSecondary),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(transportText(context, t), style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(context.tr('transport_${t}_sub'), style: TextStyle(color: c.textSecondary, fontSize: 13)),
              ]),
            ),
            Icon(_transport == t ? Icons.radio_button_checked : Icons.radio_button_off,
                color: _transport == t ? c.primary : c.textMuted),
          ]),
        ),
    ];
  }

  List<Widget> _stepTwo(BuildContext context) {
    final c = context.c;
    final rate = ref.watch(latestRateProvider).valueOrNull;
    // one tap: today's rates as ready answers
    final suggestions = <int>{
      if (rate != null) rate.low,
      if (rate != null) ((rate.low + rate.high) / 2 / 50).round() * 50,
      if (rate != null) rate.high,
    }.toList()
      ..sort();
    return [
      SectionTitle(context.tr('lowest_price_q')),
      TextField(
        controller: _price,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
        decoration: InputDecoration(prefixText: 'Rs ', suffixText: context.tr('per_40kg')),
        onChanged: (_) => setState(() {}),
      ),
      if (suggestions.isNotEmpty) ...[
        const SizedBox(height: 10),
        Text(context.tr('todays_rate_tap'), style: TextStyle(color: c.textSecondary, fontSize: 13)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final v in suggestions)
            ChoiceChip(
              label: Text(rs(v), style: const TextStyle(fontSize: 16)),
              selected: _priceValue == v,
              onSelected: (_) => setState(() => _price.text = '$v'),
            ),
        ]),
      ],
      SectionTitle(context.tr('location')),
      if (_pos != null)
        MiniMap(lat: _pos!.latitude, lng: _pos!.longitude, height: 220, zoom: 15)
      else
        AppCard(
          child: Row(children: [
            if (_locating)
              const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
            else
              Icon(Icons.location_off, color: c.danger),
            const SizedBox(width: 12),
            Expanded(
              child: Text(_locating
                  ? context.tr('getting_location')
                  : (_posError == null ? context.tr('need_location') : errorText(context, _posError!))),
            ),
            if (!_locating) TextButton(onPressed: _locate, child: Text(context.tr('retry'))),
          ]),
        ),
      if (_pos != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(children: [
            Icon(Icons.gps_fixed, size: 16, color: c.success),
            const SizedBox(width: 6),
            Expanded(
              child: Text(context.tr('gps_saved', {'acc': _pos!.accuracy.round()}),
                  style: TextStyle(color: c.textSecondary, fontSize: 13)),
            ),
            TextButton.icon(
              onPressed: _locating ? null : _locate,
              icon: const Icon(Icons.my_location, size: 18),
              label: Text(context.tr('refresh')),
            ),
          ]),
        ),
      const SizedBox(height: 12),
      TextField(
        controller: _landmark,
        maxLength: 80,
        decoration: InputDecoration(
            labelText: context.tr('landmark_optional'), hintText: context.tr('landmark_hint'), prefixIcon: const Icon(Icons.place_outlined)),
      ),
    ];
  }
}
