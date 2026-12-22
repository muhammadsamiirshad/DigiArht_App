import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../l10n/l10n.dart';
import '../common/widgets.dart';
import 'nearby_state.dart';

/// Screen 13 (FR-19): distance, minimum quantity, grade and transport terms.
Future<void> showFilterSheet(BuildContext context, WidgetRef ref) async {
  final next = await showModalBottomSheet<NearbyFilter>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _FilterSheet(initial: ref.read(nearbyFilterProvider)),
  );
  if (next != null) ref.read(nearbyFilterProvider.notifier).state = next;
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.initial});
  final NearbyFilter initial;
  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late NearbyFilter _f = widget.initial;
  static const _munPresets = [50, 100, 250, 500];

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      maxChildSize: 0.95,
      builder: (context, scroll) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
          child: Row(children: [
            Expanded(child: Text(context.tr('filters'), style: Theme.of(context).textTheme.titleLarge)),
            TextButton(onPressed: () => setState(() => _f = const NearbyFilter()), child: Text(context.tr('reset'))),
          ]),
        ),
        Expanded(
          child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
            SectionTitle(context.tr('crop')),
            Wrap(spacing: 8, children: [
              ChoiceChip(label: Text(context.tr('maize_corn')), selected: true, onSelected: (_) {}),
            ]),
            SectionTitle(context.tr('radius'), trailing: Text('${_f.radiusKm.round()} km',
                style: TextStyle(color: c.primary, fontWeight: FontWeight.w700))),
            Slider(
              min: 5,
              max: 100,
              divisions: 19,
              value: _f.radiusKm.clamp(5.0, 100.0),
              label: '${_f.radiusKm.round()} km',
              onChanged: (v) => setState(() => _f = _f.copyWith(radiusKm: v)),
            ),
            Row(children: [
              Text('5 km', style: TextStyle(color: c.textMuted, fontSize: 12)),
              const Spacer(),
              Text('100 km', style: TextStyle(color: c.textMuted, fontSize: 12)),
            ]),
            SectionTitle(context.tr('min_quantity')),
            Wrap(spacing: 8, runSpacing: 8, children: [
              ChoiceChip(
                label: Text(context.tr('any')),
                selected: _f.minMun == null,
                onSelected: (_) => setState(() => _f = _f.copyWith(minMun: () => null)),
              ),
              for (final m in _munPresets)
                ChoiceChip(
                  label: Text('$m+ ${context.tr('mun')}'),
                  selected: _f.minMun == m.toDouble(),
                  onSelected: (_) => setState(() => _f = _f.copyWith(minMun: () => m.toDouble())),
                ),
            ]),
            SectionTitle(context.tr('grade')),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final g in const ['good', 'medium', 'moldy'])
                FilterChip(
                  avatar: CircleAvatar(backgroundColor: AppTheme.gradeColor(g), radius: 6),
                  label: Text(gradeName(context, g)),
                  selected: _f.grades.contains(g),
                  onSelected: (on) => setState(() {
                    final s = {..._f.grades};
                    on ? s.add(g) : s.remove(g);
                    _f = _f.copyWith(grades: s);
                  }),
                ),
            ]),
            SectionTitle(context.tr('transport_terms')),
            Wrap(spacing: 8, runSpacing: 8, children: [
              ChoiceChip(
                label: Text(context.tr('any')),
                selected: _f.transport == null,
                onSelected: (_) => setState(() => _f = _f.copyWith(transport: () => null)),
              ),
              for (final t in const ['buyer_collects', 'farmer_delivers'])
                ChoiceChip(
                  label: Text(transportText(context, t)),
                  selected: _f.transport == t,
                  onSelected: (_) => setState(() => _f = _f.copyWith(transport: () => t)),
                ),
            ]),
          ]),
        ),
        BottomActions(children: [
          FilledButton(onPressed: () => Navigator.of(context).pop(_f), child: Text(context.tr('apply_filters'))),
        ]),
      ]),
    );
  }
}
