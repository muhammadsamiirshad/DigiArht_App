import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';
import '../profile/help_screen.dart';

final _penaltiesProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) => ref.watch(repoProvider).myPenalties());

/// Screen 23 (FR-26): a farmer reported that this agent did not complete a deal: rating lowered and bidding
/// paused until a date. Values come from app_settings (penalty_days, rating_penalty).
class PenaltyScreen extends ConsumerWidget {
  const PenaltyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final st = ref.watch(agentStatusProvider).valueOrNull;
    final pens = ref.watch(_penaltiesProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('bidding_status'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: c.danger.withValues(alpha: .15), borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Icon(Icons.gpp_bad_outlined, color: c.danger),
            const SizedBox(width: 10),
            Expanded(child: Text(context.tr('agent_lock'), style: TextStyle(color: c.danger, fontWeight: FontWeight.w700))),
          ]),
        ),
        const SizedBox(height: 20),
        Center(child: IconCircle(icon: Icons.block, color: c.danger, size: 96)),
        const SizedBox(height: 16),
        Text(context.tr(st?.isPenalised == true ? 'bidding_banned' : 'no_active_ban'),
            textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(context.tr('penalty_body'), textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary, height: 1.4)),
        const SizedBox(height: 20),
        if (st != null)
          AppCard(
            borderColor: c.danger.withValues(alpha: .4),
            child: Column(children: [
              if (st.penalisedUntil != null)
                KeyValue(context.tr('bidding_ban_until'), dateTimeText(st.penalisedUntil!), valueColor: c.danger, bold: true),
              KeyValue(context.tr('current_rating'), '★ ${st.rating.toStringAsFixed(1)} / 5', valueColor: c.warning),
              KeyValue(context.tr('deals_completed'), '${st.completed}'),
              KeyValue(context.tr('ghost_incidents'), '${st.failed}', valueColor: st.failed > 0 ? c.danger : null),
            ]),
          ),
        SectionTitle(context.tr('reports')),
        pens.when(
          loading: () => const SkeletonBox(height: 80, radius: 16),
          error: (e, _) => Text(errorText(context, e)),
          data: (list) => list.isEmpty
              ? Text(context.tr('no_reports'), style: TextStyle(color: c.textSecondary))
              : Column(children: [
                  for (final p in list)
                    AppCard(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${context.tr('deal')} #${(p['deal_id'] as String).substring(0, 6).toUpperCase()} · '
                            '${dateText(DateTime.parse(p['created_at'] as String))}',
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                        if ((p['reason'] as String?)?.isNotEmpty == true)
                          Text(p['reason'] as String, style: TextStyle(color: c.textSecondary)),
                        Text(context.tr('ban_until_line', {'date': dateTimeText(DateTime.parse(p['suspended_until'] as String))}),
                            style: TextStyle(color: c.danger, fontSize: 12)),
                      ]),
                    ),
                ]),
        ),
        const SizedBox(height: 12),
        InfoBanner(text: context.tr('penalty_warning'), icon: Icons.info_outline, color: c.warning),
      ]),
      bottomNavigationBar: BottomActions(children: [
        FilledButton.icon(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HelpScreen())),
          icon: const Icon(Icons.support_agent),
          label: Text(context.tr('contact_support')),
        ),
      ]),
    );
  }
}
