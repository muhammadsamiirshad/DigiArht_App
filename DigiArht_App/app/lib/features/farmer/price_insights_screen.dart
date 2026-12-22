import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../grading/price_engine.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';

final _historyProvider = FutureProvider.autoDispose.family<List<PricePoint>, (String, int)>(
    (ref, k) => ref.watch(repoProvider).priceHistory(market: k.$1, months: k.$2));

final _outlookProvider = FutureProvider<Outlook?>((ref) => Outlook.load());

/// Screen 40: a market's stored monthly prices (AMIS, DIR-04), today's rate, the 3-month outlook (outlook-v1)
/// and the other markets. Monthly averages, not today's rate of a grade: shown as background only.
class PriceInsightsScreen extends ConsumerStatefulWidget {
  const PriceInsightsScreen({super.key});
  @override
  ConsumerState<PriceInsightsScreen> createState() => _PriceInsightsScreenState();
}

class _PriceInsightsScreenState extends ConsumerState<PriceInsightsScreen> {
  String _market = 'Okara';
  int _months = 12;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final board = ref.watch(priceBoardProvider);
    final hist = ref.watch(_historyProvider((_market, _months)));
    final outlook = ref.watch(_outlookProvider).valueOrNull;
    final markets = board.valueOrNull?.map((r) => r.market).toList() ?? [_market];
    final row = board.valueOrNull?.where((r) => r.market == _market).firstOrNull;

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('price_insights'))),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(priceBoardProvider);
          ref.invalidate(_historyProvider((_market, _months)));
        },
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          DropdownButtonFormField<String>(
            key: ValueKey('market-$_market-${markets.length}'),
            initialValue: markets.contains(_market) ? _market : null,
            isExpanded: true,
            decoration: InputDecoration(labelText: context.tr('market'), prefixIcon: const Icon(Icons.storefront_outlined)),
            items: [for (final m in markets.toSet()) DropdownMenuItem(value: m, child: Text(m))],
            onChanged: (v) => setState(() => _market = v ?? _market),
          ),
          const SizedBox(height: 12),
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('todays_rate_grade_a'), style: TextStyle(color: c.textSecondary, fontSize: 13)),
              const SizedBox(height: 4),
              if (row?.rateHigh != null) ...[
                Text('${rs(row!.rateLow)} - ${number(row.rateHigh)}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                Text('${context.tr('per_40kg')} · ${dateText(row.rateDate!)}', style: TextStyle(color: c.textSecondary)),
              ] else
                Text(context.tr('no_rate_for_market'), style: TextStyle(color: c.textSecondary)),
            ]),
          ),
          SectionTitle(context.tr('price_trend'),
              trailing: SegmentedButton<int>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [
                  ButtonSegment(value: 6, label: Text('6M')),
                  ButtonSegment(value: 12, label: Text('1Y')),
                  ButtonSegment(value: 36, label: Text('3Y')),
                ],
                selected: {_months},
                onSelectionChanged: (s) => setState(() => _months = s.first),
              )),
          AppCard(
            child: hist.when(
              loading: () => const SkeletonBox(height: 200),
              error: (e, _) => SizedBox(height: 120, child: Center(child: Text(errorText(context, e)))),
              data: (pts) => pts.length < 2
                  ? SizedBox(height: 120, child: Center(child: Text(context.tr('no_history'))))
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _TrendSummary(points: pts),
                      const SizedBox(height: 12),
                      SizedBox(height: 180, child: LineChart(points: pts)),
                      const SizedBox(height: 8),
                      Text(context.tr('amis_note'), style: TextStyle(color: c.textMuted, fontSize: 12)),
                    ]),
            ),
          ),
          if (outlook != null) ...[
            SectionTitle(context.tr('outlook_3m')),
            _OutlookCard(o: outlook.forMonth(DateTime.now().month)),
          ],
          SectionTitle(context.tr('regional_comparison')),
          board.when(
            loading: () => const SkeletonBox(height: 160, radius: 16),
            error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(priceBoardProvider)),
            data: (rows) => MenuCard(children: [
              for (final r in rows.take(12))
                ListTile(
                  onTap: () => setState(() => _market = r.market),
                  selected: r.market == _market,
                  selectedTileColor: c.primaryMuted.withValues(alpha: .25),
                  title: Text(r.market, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${r.district ?? ''}  ${context.tr('amis_month', {'date': shortDate(r.priceDate)})}',
                      style: TextStyle(color: c.textSecondary, fontSize: 12)),
                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(rs(r.price.round()), style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (r.changePct != null)
                      Text('${r.changePct! >= 0 ? '+' : ''}${r.changePct!.toStringAsFixed(1)}%',
                          style: TextStyle(color: r.changePct! >= 0 ? c.success : c.danger, fontSize: 12)),
                  ]),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _TrendSummary extends StatelessWidget {
  const _TrendSummary({required this.points});
  final List<PricePoint> points;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final last = points.last.price;
    final first = points.first.price;
    final ch = first == 0 ? 0.0 : (last - first) / first * 100;
    final lo = points.map((p) => p.price).reduce(math.min);
    final hi = points.map((p) => p.price).reduce(math.max);
    return Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(rs(last.round()), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          Text('${context.tr('latest_month')} · ${shortDate(points.last.date)}', style: TextStyle(color: c.textSecondary, fontSize: 12)),
        ]),
      ),
      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        StatusPill('${ch >= 0 ? '+' : ''}${ch.toStringAsFixed(1)}%', color: ch >= 0 ? c.success : c.danger,
            icon: ch >= 0 ? Icons.trending_up : Icons.trending_down),
        const SizedBox(height: 4),
        Text('${number(lo.round())} – ${number(hi.round())}', style: TextStyle(color: c.textSecondary, fontSize: 12)),
      ]),
    ]);
  }
}

class _OutlookCard extends StatelessWidget {
  const _OutlookCard({required this.o});
  final Map<String, dynamic> o;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final pct = (o['expected_change_pct'] as num).toDouble();
    final r = (o['range80_pct'] as List).cast<num>();
    String s(num v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)}%';
    return AppCard(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconCircle(icon: pct >= 0 ? Icons.trending_up : Icons.trending_down, color: pct >= 0 ? c.success : c.danger),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('outlook_line', {'pct': s(pct), 'lo': s(r[0]), 'hi': s(r[1])}),
                style: const TextStyle(fontWeight: FontWeight.w600, height: 1.35)),
            const SizedBox(height: 6),
            Text(context.tr('outlook_note'), style: TextStyle(color: c.textMuted, fontSize: 12)),
          ]),
        ),
      ]),
    );
  }
}

/// A simple line chart of prices (no chart package).
class LineChart extends StatelessWidget {
  const LineChart({super.key, required this.points});
  final List<PricePoint> points;
  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.infinite,
        painter: _LinePainter(points, context.c.primary, context.c.border, context.c.textMuted),
      );
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.points, this.color, this.grid, this.label);
  final List<PricePoint> points;
  final Color color, grid, label;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 44.0, bottom = 18.0;
    final w = size.width - left, h = size.height - bottom;
    final ys = points.map((p) => p.price).toList();
    var lo = ys.reduce(math.min), hi = ys.reduce(math.max);
    if (hi - lo < 1) {
      hi += 50;
      lo -= 50;
    }
    final pad = (hi - lo) * 0.1;
    lo -= pad;
    hi += pad;
    final t0 = points.first.date.millisecondsSinceEpoch.toDouble();
    final t1 = points.last.date.millisecondsSinceEpoch.toDouble();
    Offset at(PricePoint p) => Offset(
        left + (t1 == t0 ? 0 : (p.date.millisecondsSinceEpoch - t0) / (t1 - t0)) * w, h - (p.price - lo) / (hi - lo) * h);

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = h * i / 3;
      canvas.drawLine(Offset(left, y), Offset(size.width, y), gridPaint);
      final v = hi - (hi - lo) * i / 3;
      final tp = TextPainter(
          text: TextSpan(text: number(v.round()), style: TextStyle(color: label, fontSize: 10)),
          textDirection: TextDirection.ltr)
        ..layout();
      tp.paint(canvas, Offset(0, y - tp.height / 2));
    }
    for (final p in [points.first, points.last]) {
      final tp = TextPainter(
          text: TextSpan(text: shortDate(p.date), style: TextStyle(color: label, fontSize: 10)),
          textDirection: TextDirection.ltr)
        ..layout();
      final x = at(p).dx - (p == points.last ? tp.width : 0);
      tp.paint(canvas, Offset(x.clamp(left, size.width - tp.width), h + 4));
    }

    final path = Path()..moveTo(at(points.first).dx, at(points.first).dy);
    for (final p in points.skip(1)) {
      final o = at(p);
      path.lineTo(o.dx, o.dy);
    }
    final fill = Path.from(path)
      ..lineTo(at(points.last).dx, h)
      ..lineTo(at(points.first).dx, h)
      ..close();
    canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color.withValues(alpha: 0.30), color.withValues(alpha: 0.0)],
          ).createShader(Rect.fromLTWH(0, 0, size.width, h)));
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeWidth = 2.5
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round);
    canvas.drawCircle(at(points.last), 4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _LinePainter old) => old.points != points || old.color != color;
}
