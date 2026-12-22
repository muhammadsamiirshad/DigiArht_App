import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';
import 'capture_screen.dart';
import 'farmer_listing_screen.dart';
import 'result_cards.dart';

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
