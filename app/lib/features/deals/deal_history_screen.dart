import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';
import 'deal_screen.dart';

/// Screen 25: every deal of the signed-in user, with totals.
class DealHistoryScreen extends ConsumerStatefulWidget {
  const DealHistoryScreen({super.key});
  @override
  ConsumerState<DealHistoryScreen> createState() => _DealHistoryScreenState();
}

class _DealHistoryScreenState extends ConsumerState<DealHistoryScreen> {
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final deals = ref.watch(myDealsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('deal_history'))),
      body: AsyncBody<List<Deal>>(
        value: deals,
        onRetry: () => ref.invalidate(myDealsProvider),
        data: (all) {
          final done = all.where((d) => d.status == 'completed').toList();
          final volume = done.fold<double>(0, (s, d) => s + d.price * d.quantityKg / 40);
          final kg = done.fold<double>(0, (s, d) => s + d.quantityKg);
          final shown = _filter == 'all' ? all : all.where((d) => d.status == _filter).toList();
          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(myDealsProvider);
              await ref.read(myDealsProvider.future);
            },
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
              AppCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(context.tr('total_traded'), style: TextStyle(color: c.textSecondary, fontSize: 13)),
                  const SizedBox(height: 4),
                  Text(rs(volume.round()), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: _mini(context, munText(kg), context.tr('grain_traded'))),
                    Expanded(child: _mini(context, '${done.length}', context.tr('deals_completed'))),
                    Expanded(
                        child: _mini(context, '${all.where((d) => d.status == 'failed').length}', context.tr('deals_reported'))),
                  ]),
                ]),
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final f in const ['all', 'in_fulfilment', 'completed', 'failed', 'expired'])
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: ChoiceChip(
                        label: Text(f == 'all'
                            ? '${context.tr('all')} (${all.length})'
                            : '${context.tr('deal_status_$f')} (${all.where((d) => d.status == f).length})'),
                        selected: _filter == f,
                        onSelected: (_) => setState(() => _filter = f),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 12),
              if (shown.isEmpty)
                SizedBox(height: 300, child: EmptyView(icon: Icons.receipt_long_outlined, text: context.tr('no_deals')))
              else
                for (final d in shown) _DealTile(deal: d),
            ]),
          );
        },
      ),
    );
  }

  Widget _mini(BuildContext context, String v, String l) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(v, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        Text(l, style: TextStyle(color: context.c.textSecondary, fontSize: 12)),
      ]);
}

class _DealTile extends ConsumerWidget {
  const _DealTile({required this.deal});
  final Deal deal;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final d = deal;
    final col = dealStatusColor(context, d.status);
    return AppCard(
      margin: const EdgeInsets.only(bottom: 10),
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => DealScreen(dealId: d.id)));
        ref.invalidate(myDealsProvider);
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('${context.tr('lot')} #${d.listingId.substring(0, 6).toUpperCase()}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(width: 8),
          Text(dateText(d.createdAt), style: TextStyle(color: c.textMuted, fontSize: 12)),
          const Spacer(),
          StatusPill(context.tr('deal_status_${d.status}'), color: col),
        ]),
        const SizedBox(height: 10),
        KeyValue(context.tr('quantity'), qtyText(d.quantityKg)),
        KeyValue(context.tr('agreed_rate'), '${rs(d.price)} / 40 kg'),
        KeyValue(context.tr('total_value'), rs((d.price * d.quantityKg / 40).round()), valueColor: c.success, bold: true),
      ]),
    );
  }
}
