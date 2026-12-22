import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../common/widgets.dart';

/// The grading result as cards, used on the result screen (screen 34) and on the farmer's listing:
/// GradeCard (grade, quality score, badges), PriceCard (today's range), OutlookCard (3-month outlook, kept
/// separate from today's price) and GradeNotes (every note the grading API returned).

/// Screen 34 certificate: grade as a word and a colour, 0-10 bar, flags, each photo's grade (FR-10, FR-32).
class GradeCard extends StatelessWidget {
  const GradeCard({super.key, required this.grade, required this.qualityScore, required this.flags,
      this.samples = const [], this.modelVersion});
  final String? grade;
  final double? qualityScore;
  final GradeFlags flags;
  final List<String> samples;
  final String? modelVersion;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final col = AppTheme.gradeColor(grade);
    return AppCard(
      borderColor: col.withValues(alpha: .5),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.workspace_premium_outlined, size: 18, color: c.textSecondary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(context.tr('quality_certificate'),
                style: TextStyle(color: c.textSecondary, fontWeight: FontWeight.w600, fontSize: 13)),
          ),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          GradeSeal(grade: grade),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(gradeName(context, grade), style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: col)),
              if (qualityScore != null)
                Text.rich(TextSpan(children: [
                  TextSpan(text: qualityScore!.toStringAsFixed(1),
                      style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                  TextSpan(text: ' / 10  ${context.tr('quality_score')}', style: TextStyle(color: c.textSecondary)),
                ])),
            ]),
          ),
        ]),
        if (qualityScore != null) ...[
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: qualityScore! / 10, minHeight: 10, color: col),
          ),
        ],
        if (flags.lowConfidence || flags.moldWarning) const SizedBox(height: 12),
        Wrap(spacing: 6, runSpacing: 6, children: [
          if (flags.lowConfidence) StatusPill(context.tr('flag_low_confidence'), color: c.warning, icon: Icons.help_outline),
          if (flags.moldWarning) StatusPill(context.tr('flag_mold_warning'), color: c.danger, icon: Icons.warning_amber),
        ]),
      ]),
    );
  }
}

/// FR-12, FR-13, NFR-12: the range, what it is based on, and the 3-month outlook.
class PriceCard extends StatelessWidget {
  const PriceCard({super.key, required this.price});
  final PriceEstimate price;

  String _explainLine(BuildContext context, Map<String, dynamic> e) => switch (e['key']) {
        'market_rate' => context.tr('explain_market_rate',
            {'market': e['market'], 'low': number(e['low'] as num?), 'high': number(e['high'] as num?), 'date': e['date']}),
        'amis_stored_price' => context.tr('explain_amis_stored',
            {'market': e['market'], 'price': number(e['low'] as num?), 'date': e['date']}),
        'grade' => context.tr('explain_grade',
            {'grade': gradeName(context, e['grade'] as String?), 'pct': ((e['confidence'] as num) * 100).round()}),
        'medium_factor' => context.tr('explain_b_factor', {'pct': ((e['factor'] as num) * 100).round()}),
        'moldy_below' => context.tr('explain_c_below', {'amount': number(e['below'] as num?)}),
        'uncertain_two_grades' => context.tr('explain_uncertain',
            {'grades': (e['grades'] as List).map((g) => gradeName(context, g as String)).join(' / ')}),
        'older_data' => context.tr('explain_stale', {'days': e['days_old']}),
        'quality_score' => context.tr('explain_quality', {'q': e['value']}),
        _ => '',
      };

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    if (!price.available) {
      return AppCard(
        child: Row(children: [
          Icon(Icons.price_change_outlined, color: c.warning),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('price_unavailable'), style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(context.tr('err_${price.raw['reason'] ?? 'NO_MARKET_DATA'}'), style: TextStyle(color: c.textSecondary)),
            ]),
          ),
        ]),
      );
    }
    final lines = [for (final e in price.factors) _explainLine(context, e)].where((t) => t.isNotEmpty).toList();
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.price_check, size: 18, color: c.textSecondary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(context.tr('fair_price_at', {'market': price.market}),
                style: TextStyle(color: c.textSecondary, fontWeight: FontWeight.w600, fontSize: 13)),
          ),
        ]),
        const SizedBox(height: 6),
        // always a range, never one exact price
        Text(priceRangeText(context, price.low, price.high),
            style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: c.success)),
        Text(context.tr('per_40kg'), style: TextStyle(color: c.textSecondary)),
        if (price.uncertain && price.gradesInRange.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(context.tr('range_covers', {'grades': price.gradesInRange.map((g) => gradeName(context, g)).join(' / ')}),
                style: TextStyle(color: c.warning, fontSize: 13)),
          ),
        if (price.isStale) ...[
          const SizedBox(height: 8),
          InfoBanner(text: context.tr('stale_price_warning'), icon: Icons.history, color: c.warning),
        ],
        if (lines.isNotEmpty)
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              iconColor: c.primary,
              collapsedIconColor: c.primary,
              title: Text(context.tr('why_this_price'), style: TextStyle(color: c.primary, fontWeight: FontWeight.w600)),
              children: [
                for (final t in lines)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Container(width: 6, height: 6, decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(t, style: const TextStyle(height: 1.35))),
                    ]),
                  ),
              ],
            ),
          ),
      ]),
    );
  }
}

/// The 3-month outlook, kept apart from today's price: a seasonal tendency, not a prediction.
class OutlookCard extends StatelessWidget {
  const OutlookCard({super.key, required this.outlook});
  final Map<String, dynamic> outlook;

  static String _signed(num v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)}%';

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final pct = (outlook['expected_change_pct'] as num?) ?? 0;
    final range = (outlook['range80_pct'] as List?)?.cast<num>();
    final in3 = outlook['price_range_in_3_months'] is Map ? Map<String, dynamic>.from(outlook['price_range_in_3_months'] as Map) : null;
    final note = outlook['note'] as String?;
    return AppCard(
      color: c.elevated,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(pct >= 0 ? Icons.trending_up : Icons.trending_down, color: pct >= 0 ? c.success : c.danger),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('outlook_3m'), style: TextStyle(color: c.textSecondary, fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 4),
            Text(
              range == null || range.length < 2
                  ? _signed(pct)
                  : context.tr('outlook_line', {'pct': _signed(pct), 'lo': _signed(range[0]), 'hi': _signed(range[1])}),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (in3 != null && in3['high'] != null) ...[
              const SizedBox(height: 2),
              Text('${context.tr('in_3_months')}: ${priceRangeText(context, (in3['low'] as num?)?.toInt(), (in3['high'] as num).toInt())}',
                  style: TextStyle(color: c.textSecondary, fontSize: 13)),
            ],
            const SizedBox(height: 4),
            Text(note ?? context.tr('outlook_note'), style: TextStyle(fontSize: 12, color: c.textMuted)),
          ]),
        ),
      ]),
    );
  }
}

/// Every note the grading API returned, always shown (they include the required disclaimers).
/// Without API notes (older listings) the app's own reference note is shown.
class GradeNotes extends StatelessWidget {
  const GradeNotes({super.key, required this.notes});
  final List<String> notes;
  @override
  Widget build(BuildContext context) {
    if (notes.isEmpty) return const ReferenceNotice();
    final c = context.c;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final n in notes)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.info_outline, size: 15, color: c.textMuted),
            const SizedBox(width: 6),
            Expanded(child: Text(n, style: TextStyle(color: c.textSecondary, fontSize: 12.5, height: 1.35))),
          ]),
        ),
    ]);
  }
}
