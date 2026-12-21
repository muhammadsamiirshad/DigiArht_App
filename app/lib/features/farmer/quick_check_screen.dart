import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';
import 'capture_screen.dart';
import 'grading_screen.dart' show GradeCard, PriceCard;

/// Phase 1 quick grain check: live photos -> the server's checks, the v2 grading pipeline and the price
/// service -> grade, quality score, the result of each photo, price range and outlook. Nothing is saved and
/// no listing is made, so the models can be shown on as many handfuls as needed.
class QuickCheckScreen extends ConsumerStatefulWidget {
  const QuickCheckScreen({super.key});
  @override
  ConsumerState<QuickCheckScreen> createState() => _QuickCheckScreenState();
}

class _QuickCheckScreenState extends ConsumerState<QuickCheckScreen> {
  int _count = 3;
  bool _busy = false;
  List<CapturedPhoto> _photos = [];
  Map<String, dynamic>? _result;
  Object? _error;

  Future<void> _start() async {
    final photos = await Navigator.of(context)
        .push<List<CapturedPhoto>>(MaterialPageRoute(builder: (_) => CaptureScreen(photoCount: _count)));
    if (photos == null || photos.isEmpty || !mounted) return;
    setState(() {
      _photos = photos;
      _busy = true;
      _result = null;
      _error = null;
    });
    try {
      final r = await ref.read(repoProvider).gradeCheck(photos.map((p) => p.bytes).toList());
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('quick_check')), actions: const [LanguageButton()]),
        body: _busy
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(context.tr('grading_photos')),
                ]),
              )
            : ListView(padding: const EdgeInsets.all(16), children: [
                if (_result == null && _error == null) _intro(context),
                if (_error != null) ..._errorView(context, _error!),
                if (_result != null) ..._resultView(context, _result!),
              ]),
      );

  Widget _intro(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('quick_check_intro')),
            const SizedBox(height: 16),
            Text(context.tr('how_many_photos'), style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 6),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 1, label: Text('1')),
                ButtonSegment(value: 3, label: Text('3')),
              ],
              selected: {_count},
              onSelectionChanged: (v) => setState(() => _count = v.first),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: _start, icon: const Icon(Icons.camera_alt), label: Text(context.tr('take_photos'))),
          ]),
        ),
      );

  List<Widget> _errorView(BuildContext context, Object e) {
    final rejected = e is ApiException && e.code == 'PHOTO_REJECTED'
        ? ((e.detail['photos'] as List?) ?? const []).map((p) => Map<String, dynamic>.from(p as Map)).toList()
        : const <Map<String, dynamic>>[];
    return [
      Card(
        color: context.c.danger.withValues(alpha: .12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(errorText(context, e), style: const TextStyle(fontWeight: FontWeight.bold)),
            for (final p in rejected)
              Text(context.tr('photo_n_rejected', {
                'n': (p['index'] as int) + 1,
                'reasons': ((p['reasons'] as List?) ?? const []).map((r) => context.tr('photo_$r')).join(', '),
              })),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(onPressed: _start, icon: const Icon(Icons.camera_alt), label: Text(context.tr('try_again'))),
    ];
  }

  List<Widget> _resultView(BuildContext context, Map<String, dynamic> r) {
    final g = GradingResult(r);
    final price = r['price'] == null ? null : PriceEstimate(Map<String, dynamic>.from(r['price'] as Map));
    final samples = g.samples;
    return [
      GradeCard(grade: g.grade, qualityScore: g.qualityScore, flags: g.flags),
      SectionTitle(context.tr('each_photo')),
      SizedBox(
        height: 150,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: _photos.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) {
            final s = i < samples.length ? samples[i] : const <String, dynamic>{};
            return SizedBox(
              width: 110,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(_photos[i].bytes, width: 110, height: 90, fit: BoxFit.cover),
                ),
                const SizedBox(height: 4),
                Text(gradeName(context, s['grade'] as String?), style: const TextStyle(fontWeight: FontWeight.bold)),
                if (s['confidence'] != null)
                  Text(context.tr('sure_pct', {'pct': ((s['confidence'] as num) * 100).round()}),
                      style: const TextStyle(fontSize: 12)),
                if (s['checked_by_referee'] == true)
                  Text(context.tr('checked_by_referee'), style: TextStyle(fontSize: 11, color: context.c.textSecondary)),
              ]),
            );
          },
        ),
      ),
      const SizedBox(height: 8),
      if (price != null) PriceCard(price: price),
      const SizedBox(height: 8),
      const ReferenceNotice(),
      const SizedBox(height: 8),
      Text(
        '${context.tr('model_version', {'v': g.modelVersion})}  ·  ${context.tr('server_time_ms', {'ms': r['latency_ms']})}\n'
        '${context.tr('quick_check_not_saved')}',
        style: TextStyle(fontSize: 12, color: context.c.textSecondary),
      ),
      const SizedBox(height: 16),
      FilledButton.icon(onPressed: _start, icon: const Icon(Icons.camera_alt), label: Text(context.tr('check_again'))),
    ];
  }
}
