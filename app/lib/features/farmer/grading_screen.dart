import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../core/api_client.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';
import 'capture_screen.dart';
import 'farmer_listing_screen.dart';

/// Photos waiting for a grade are kept on the phone until grading succeeds (NFR-09).
class DraftPhotos {
  static Future<Directory> _dir(String listingId) async =>
      Directory('${(await getApplicationDocumentsDirectory()).path}/drafts/$listingId');

  static Future<void> save(String listingId, List<CapturedPhoto> photos) async {
    final d = await _dir(listingId);
    if (await d.exists()) await d.delete(recursive: true);
    await d.create(recursive: true);
    for (var i = 0; i < photos.length; i++) {
      final base = '${d.path}/$i-${photos[i].capturedAt.millisecondsSinceEpoch}';
      await File('$base.jpg').writeAsBytes(photos[i].original);
      await File('$base.small.jpg').writeAsBytes(photos[i].bytes);
    }
  }

  static Future<List<CapturedPhoto>?> load(String listingId) async {
    final d = await _dir(listingId);
    if (!await d.exists()) return null;
    final originals = d.listSync().whereType<File>()
        .where((f) => f.path.endsWith('.jpg') && !f.path.endsWith('.small.jpg')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    if (originals.isEmpty) return null;
    final out = <CapturedPhoto>[];
    for (final f in originals) {
      final small = File(f.path.replaceFirst(RegExp(r'\.jpg$'), '.small.jpg'));
      final original = await f.readAsBytes();
      final name = f.uri.pathSegments.last;
      out.add(CapturedPhoto(original, await small.exists() ? await small.readAsBytes() : original,
          DateTime.fromMillisecondsSinceEpoch(int.parse(name.split('-').last.split('.').first)), null));
    }
    return out;
  }

  static Future<void> clear(String listingId) async {
    final d = await _dir(listingId);
    if (await d.exists()) await d.delete(recursive: true);
  }
}

/// UC-02 steps 5-8, wireframe (b): send the photos (INT-01), then ask for the price (INT-02, Fig. 4.9), show the
/// grade as a word and a colour with the 0-10 quality score (FR-10), the price range per 40 kg with its main
/// reasons (FR-12, FR-13) and the guide-only note (ER-02); publish or keep as draft.
class GradingScreen extends ConsumerStatefulWidget {
  const GradingScreen({super.key, required this.listingId, required this.photos});
  final String listingId;
  final List<CapturedPhoto> photos;

  @override
  ConsumerState<GradingScreen> createState() => _GradingScreenState();
}

class _GradingScreenState extends ConsumerState<GradingScreen> {
  late List<CapturedPhoto> _photos = List.of(widget.photos);
  GradingResult? _result;
  PriceEstimate? _price;
  Object? _error;
  Object? _priceError;
  bool _pricing = false;
  bool _busy = false;
  bool _publishing = false;

  @override
  void initState() {
    super.initState();
    _send();
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(repoProvider);
    try {
      await DraftPhotos.save(widget.listingId, _photos);
      final r = await repo.gradeListing(widget.listingId,
          originals: _photos.map((p) => p.original).toList(),
          previews: _photos.map((p) => p.bytes).toList(),
          meta: {
            'captured_at': _photos.map((p) => p.capturedAt.toUtc().toIso8601String()).toList(),
            'device_model': _photos.first.deviceModel,
            'source': 'in_app_camera',
          });
      await DraftPhotos.clear(widget.listingId);
      if (!mounted) return;
      setState(() => _result = r);
      await _getPrice();
    } on PostgrestException catch (e) {
      if (e.message.startsWith('ALREADY_GRADED')) {
        // the grade was saved before the connection dropped: show the saved one
        await DraftPhotos.clear(widget.listingId);
        if (mounted) Navigator.of(context).pop();
        return;
      }
      if (mounted) setState(() => _error = e);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// INT-02, after the grade is ready (NFR-02). A failure keeps the listing as a graded draft (NFR-09).
  Future<void> _getPrice() async {
    setState(() {
      _pricing = true;
      _priceError = null;
    });
    try {
      final p = await ref.read(repoProvider).priceListing(widget.listingId);
      if (mounted) setState(() => _price = p);
    } catch (e) {
      if (mounted) setState(() => _priceError = e);
    } finally {
      if (mounted) setState(() => _pricing = false);
    }
  }

  /// After the API refused the photos (for example too small or not corn): take a new set.
  Future<void> _retakeAll() async {
    final photos = await Navigator.of(context).push(
        MaterialPageRoute<List<CapturedPhoto>>(builder: (_) => CaptureScreen(listingId: widget.listingId)));
    if (photos == null || photos.isEmpty) return;
    setState(() => _photos = photos);
    _send();
  }

  Future<void> _publish() async {
    setState(() => _publishing = true);
    try {
      await ref.read(repoProvider).publish(widget.listingId);
      if (!mounted) return;
      ref.invalidate(myListingsProvider);
      showSuccess(context, context.tr('listing_published'));
      Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => FarmerListingScreen(listingId: widget.listingId)));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final working = _busy || (_result != null && _pricing && _price == null);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr(working ? 'processing' : 'grade_and_price'))),
      body: working
          ? _ProcessingView(photos: _photos, pricing: _result != null)
          : _error != null
              ? _errorView(context)
              : _result == null
                  ? const SizedBox.shrink()
                  : _resultView(context, _result!),
      bottomNavigationBar: (!working && _error == null && _result != null)
          ? BottomActions(children: [
              FilledButton.icon(
                onPressed: _publishing || _pricing || _price == null ? null : _publish,
                icon: const Icon(Icons.campaign_outlined),
                label: Text(context.tr('publish_listing')),
              ),
              TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.tr('keep_as_draft'))),
            ])
          : null,
    );
  }

  Widget _errorView(BuildContext context) {
    final e = _error!;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(child: IconCircle(icon: Icons.cloud_off_outlined, color: context.c.danger, size: 72)),
          const SizedBox(height: 16),
          Text(errorText(context, e), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(context.tr('draft_kept'), textAlign: TextAlign.center, style: TextStyle(color: context.c.success)),
          const SizedBox(height: 24),
          if (e is ApiException && e.code == 'MODEL_REJECTED')
            FilledButton.icon(onPressed: _retakeAll, icon: const Icon(Icons.photo_camera), label: Text(context.tr('take_new_photos')))
          else
            FilledButton.icon(onPressed: _send, icon: const Icon(Icons.refresh), label: Text(context.tr('retry'))),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.tr('later'))),
        ]),
      ),
    );
  }

  Widget _resultView(BuildContext context, GradingResult r) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      GradeCard(
        grade: r.grade,
        qualityScore: r.qualityScore,
        flags: r.flags,
        samples: r.samples.map((s) => s['grade'] as String).toList(),
        modelVersion: r.modelVersion,
      ),
      const SizedBox(height: 12),
      if (_priceError != null)
        AppCard(
          child: Row(children: [
            Icon(Icons.price_change_outlined, color: context.c.warning),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('price_unavailable'), style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(errorText(context, _priceError!), style: TextStyle(color: context.c.textSecondary)),
              ]),
            ),
            TextButton(onPressed: _getPrice, child: Text(context.tr('retry'))),
          ]),
        )
      else if (_price != null) ...[
        PriceCard(price: _price!),
        if (_price!.outlook != null) ...[const SizedBox(height: 10), OutlookCard(outlook: _price!.outlook!)],
      ],
      const SizedBox(height: 12),
      GradeNotes(notes: _price?.notes.isNotEmpty == true ? _price!.notes : r.notes),
    ]);
  }
}

/// Screen 33: the photos being graded and combined, then the price.
class _ProcessingView extends StatefulWidget {
  const _ProcessingView({required this.photos, required this.pricing});
  final List<CapturedPhoto> photos;
  final bool pricing;
  @override
  State<_ProcessingView> createState() => _ProcessingViewState();
}

class _ProcessingViewState extends State<_ProcessingView> with SingleTickerProviderStateMixin {
  late final AnimationController _scan =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat(reverse: true);
  // a free server sleeps when idle: after 15 s say that the first grading can take up to a minute
  bool _slow = false;
  Timer? _slowTimer;

  @override
  void initState() {
    super.initState();
    _slowTimer = Timer(const Duration(seconds: 15), () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    _scan.dispose();
    super.dispose();
  }

  Widget _stepRow(BuildContext context, String text, bool done, bool active) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        SizedBox(
          width: 24,
          height: 24,
          child: done
              ? Icon(Icons.check_circle, color: c.success)
              : active
                  ? const CircularProgressIndicator(strokeWidth: 2.5)
                  : Icon(Icons.radio_button_unchecked, color: c.textMuted),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(text,
              style: TextStyle(color: done || active ? c.text : c.textMuted, fontWeight: active ? FontWeight.w600 : null)),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ListView(padding: const EdgeInsets.all(24), children: [
      const SizedBox(height: 8),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (final p in widget.photos)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: 88,
                height: 88,
                child: Stack(fit: StackFit.expand, children: [
                  Image.memory(p.bytes, cacheWidth: 264, fit: BoxFit.cover),
                  if (!widget.pricing)
                    AnimatedBuilder(
                      animation: _scan,
                      builder: (_, __) => Align(
                        alignment: Alignment(0, _scan.value * 2 - 1),
                        child: Container(height: 3, color: c.primary, margin: const EdgeInsets.symmetric(horizontal: 4)),
                      ),
                    )
                  else
                    Container(
                      color: Colors.black38,
                      child: const Icon(Icons.check_circle, color: Colors.greenAccent, size: 32),
                    ),
                ]),
              ),
            ),
          ),
      ]),
      const SizedBox(height: 28),
      Text(context.tr(widget.pricing ? 'working_out_price' : 'grading_wait'),
          textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Text(context.tr('processing_sub', {'n': widget.photos.length}),
          textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary)),
      const SizedBox(height: 24),
      AppCard(
        child: Column(children: [
          _stepRow(context, context.tr('proc_upload_grade', {'n': widget.photos.length}), widget.pricing, !widget.pricing),
          _stepRow(context, context.tr('proc_combine'), widget.pricing, false),
          _stepRow(context, context.tr('proc_price'), false, widget.pricing),
        ]),
      ),
      const SizedBox(height: 16),
      if (_slow && !widget.pricing)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: InfoBanner(text: context.tr('server_waking'), icon: Icons.hourglass_top, color: c.warning),
        ),
      Text(context.tr('processing_keep_open'), textAlign: TextAlign.center, style: TextStyle(color: c.textMuted, fontSize: 13)),
    ]);
  }
}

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
          if (flags.demo) const DemoTag(),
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
