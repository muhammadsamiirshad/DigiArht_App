import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../core/validators.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';

/// 35202-1234567-1 as the user types.
class CnicFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final d = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    final s = d.length > 13 ? d.substring(0, 13) : d;
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i == 5 || i == 12) b.write('-');
      b.write(s[i]);
    }
    final t = b.toString();
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

const _docKinds = ['cnic_front', 'cnic_back', 'selfie'];

/// Screens 06-08 (FR-17, UC-09): business details and CNIC number, live photos of the CNIC (the gallery is
/// locked) and an optional selfie holding it, then review and submit. Bidding stays blocked until an
/// administrator approves (screens 09-11).
class KycFlowScreen extends ConsumerStatefulWidget {
  const KycFlowScreen({super.key, this.previous});
  final KycSubmission? previous;
  @override
  ConsumerState<KycFlowScreen> createState() => _KycFlowScreenState();
}

class _KycFlowScreenState extends ConsumerState<KycFlowScreen> {
  int _step = 1;
  late final _name = TextEditingController(text: ref.read(profileProvider).valueOrNull?.fullName ?? '');
  late final _cnic = TextEditingController(text: widget.previous?.cnicNumber ?? '');
  late final _business = TextEditingController(text: widget.previous?.businessName ?? '');
  late final _market = TextEditingController(text: widget.previous?.marketName ?? 'Okara Grain Market');
  final Map<String, Uint8List> _docs = {};
  bool _agree = false;
  bool _busy = false;

  void _next() {
    if (_step == 1) {
      final name = Validators.personName(_name.text);
      if (name == null) return showInfo(context, context.tr('name_invalid'));
      if (!validCnic(_cnic.text)) return showInfo(context, context.tr('cnic_invalid'));
      final business = Validators.placeName(_business.text), market = Validators.placeName(_market.text);
      if (business == null || market == null) return showInfo(context, context.tr('business_invalid'));
      _name.text = name;
      _business.text = business;
      _market.text = market;
    }
    if (_step == 2 && (_docs['cnic_front'] == null || _docs['cnic_back'] == null)) {
      return showInfo(context, context.tr('cnic_photos_needed'));
    }
    setState(() => _step++);
  }

  Future<void> _capture(String kind) async {
    final bytes = await Navigator.of(context)
        .push<Uint8List>(MaterialPageRoute(builder: (_) => DocCaptureScreen(kind: kind)));
    if (bytes != null && mounted) setState(() => _docs[kind] = bytes);
  }

  Future<void> _submit() async {
    if (!_agree) return showInfo(context, context.tr('kyc_agree_needed'));
    setState(() => _busy = true);
    try {
      final repo = ref.read(repoProvider);
      final p = ref.read(profileProvider).valueOrNull;
      if (p != null && p.fullName != _name.text.trim()) await repo.updateProfile(name: _name.text);
      await repo.submitKyc(businessName: _business.text, marketName: _market.text, cnic: _cnic.text, docs: _docs);
      ref.invalidate(kycProvider);
      ref.invalidate(agentStatusProvider);
      ref.invalidate(profileProvider);
      if (!mounted) return;
      showSuccess(context, context.tr('kyc_submitted'));
      Navigator.of(context).pop(true);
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
          if (!didPop) setState(() => _step--);
        },
        child: Scaffold(
          appBar: AppBar(title: Text(context.tr('kyc_title'))),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
            StepBar(
                step: _step,
                of: 3,
                label: context.tr(switch (_step) { 1 => 'kyc_step_details', 2 => 'kyc_step_capture', _ => 'kyc_step_review' })),
            const SizedBox(height: 16),
            ...switch (_step) { 1 => _details(context), 2 => _capturePage(context), _ => _review(context) },
          ]),
          bottomNavigationBar: BottomActions(children: [
            if (_step < 3)
              FilledButton(onPressed: _next, child: Text(context.tr('next')))
            else
              FilledButton.icon(
                onPressed: _busy || !_agree ? null : _submit,
                icon: const Icon(Icons.send),
                label: Text(context.tr('submit_for_review')),
              ),
          ]),
        ),
      );

  List<Widget> _details(BuildContext context) => [
        Text(context.tr('kyc_details_title'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(context.tr('kyc_details_sub'), style: TextStyle(color: context.c.textSecondary)),
        const SizedBox(height: 16),
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          inputFormatters: Validators.nameInput,
          decoration: InputDecoration(labelText: context.tr('full_name_cnic'), prefixIcon: const Icon(Icons.person_outline)),
        ),
        const SizedBox(height: 12),
        Directionality(
          textDirection: TextDirection.ltr,
          child: TextField(
            controller: _cnic,
            keyboardType: TextInputType.number,
            inputFormatters: [CnicFormatter()],
            decoration: InputDecoration(
                labelText: context.tr('cnic_number'), hintText: '35202-1234567-1', prefixIcon: const Icon(Icons.badge_outlined)),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _business,
          maxLength: 100,
          decoration: InputDecoration(labelText: context.tr('business_name'), prefixIcon: const Icon(Icons.store_outlined)),
        ),
        TextField(
          controller: _market,
          maxLength: 100,
          decoration: InputDecoration(labelText: context.tr('market_name'), prefixIcon: const Icon(Icons.location_city)),
        ),
        InfoBanner(text: context.tr('kyc_privacy'), icon: Icons.lock_outline, color: context.c.success),
      ];

  List<Widget> _capturePage(BuildContext context) {
    final c = context.c;
    return [
      Text(context.tr('kyc_capture_title'), style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 6),
      Row(children: [
        Icon(Icons.no_photography_outlined, size: 16, color: c.warning),
        const SizedBox(width: 6),
        Expanded(child: Text(context.tr('kyc_gallery_locked'), style: TextStyle(color: c.textSecondary))),
      ]),
      const SizedBox(height: 16),
      for (final k in _docKinds)
        AppCard(
          margin: const EdgeInsets.only(bottom: 12),
          borderColor: _docs[k] != null ? c.success.withValues(alpha: .6) : null,
          onTap: () => _capture(k),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 84,
                height: 56,
                child: _docs[k] != null
                    ? Image.memory(_docs[k]!, fit: BoxFit.cover)
                    : Container(color: c.elevated, child: Icon(k == 'selfie' ? Icons.face : Icons.credit_card, color: c.textMuted)),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('doc_$k'), style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(context.tr(k == 'selfie' ? 'optional' : 'required'),
                    style: TextStyle(color: k == 'selfie' ? c.textSecondary : c.warning, fontSize: 12)),
              ]),
            ),
            Icon(_docs[k] != null ? Icons.check_circle : Icons.photo_camera_outlined,
                color: _docs[k] != null ? c.success : c.primary),
          ]),
        ),
    ];
  }

  List<Widget> _review(BuildContext context) {
    final c = context.c;
    return [
      Text(context.tr('kyc_review_title'), style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 16),
      AppCard(
        child: Column(children: [
          KeyValue(context.tr('full_name'), _name.text.trim()),
          KeyValue(context.tr('cnic_number'), _cnic.text),
          KeyValue(context.tr('business_name'), _business.text.trim()),
          KeyValue(context.tr('market_name'), _market.text.trim()),
        ]),
      ),
      const SizedBox(height: 12),
      Row(children: [
        for (final k in _docKinds)
          if (_docs[k] != null)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: AspectRatio(aspectRatio: 1.4, child: Image.memory(_docs[k]!, fit: BoxFit.cover)),
                  ),
                  const SizedBox(height: 4),
                  Text(context.tr('doc_$k'), style: TextStyle(fontSize: 11, color: c.textSecondary), textAlign: TextAlign.center),
                ]),
              ),
            ),
      ]),
      const SizedBox(height: 12),
      AppCard(
        padding: EdgeInsets.zero,
        child: CheckboxListTile(
          value: _agree,
          onChanged: (v) => setState(() => _agree = v ?? false),
          title: Text(context.tr('kyc_agree'), style: const TextStyle(fontSize: 14)),
        ),
      ),
      const SizedBox(height: 12),
      InfoBanner(text: context.tr('kyc_what_next'), icon: Icons.schedule),
    ];
  }
}

/// Live camera for one identity document (FR-07 applies to documents too: no gallery).
class DocCaptureScreen extends StatefulWidget {
  const DocCaptureScreen({super.key, required this.kind});
  final String kind; // cnic_front | cnic_back | selfie
  @override
  State<DocCaptureScreen> createState() => _DocCaptureScreenState();
}

class _DocCaptureScreenState extends State<DocCaptureScreen> {
  CameraController? _cam;
  Object? _error;
  bool _shooting = false;
  Uint8List? _shot;

  bool get _selfie => widget.kind == 'selfie';

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final cams = await availableCameras();
      final want = _selfie ? CameraLensDirection.front : CameraLensDirection.back;
      final cam = cams.firstWhere((x) => x.lensDirection == want, orElse: () => cams.first);
      final c = CameraController(cam, ResolutionPreset.high, enableAudio: false, imageFormatGroup: ImageFormatGroup.jpeg);
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() => _cam = c);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _cam?.dispose();
    super.dispose();
  }

  Future<void> _take() async {
    final c = _cam;
    if (c == null || _shooting) return;
    setState(() => _shooting = true);
    try {
      final f = await c.takePicture();
      final bytes = await FlutterImageCompress.compressWithFile(f.path,
          minWidth: 1400, minHeight: 1400, quality: 85, format: CompressFormat.jpeg);
      if (bytes != null && mounted) setState(() => _shot = bytes);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _shooting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _cam;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(context.tr('doc_${widget.kind}')),
      ),
      body: _error != null
          ? ErrorView(error: _error!, onRetry: () {
              setState(() => _error = null);
              _start();
            })
          : _shot != null
              ? Column(children: [
                  Expanded(child: Center(child: Image.memory(_shot!))),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                          onPressed: () => setState(() => _shot = null),
                          child: Text(context.tr('retake')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(onPressed: () => Navigator.of(context).pop(_shot), child: Text(context.tr('use_photo'))),
                      ),
                    ]),
                  ),
                ])
              : c == null || !c.value.isInitialized
                  ? const Loading()
                  : Column(children: [
                      Expanded(
                        child: Stack(fit: StackFit.expand, children: [
                          Center(child: CameraPreview(c)),
                          IgnorePointer(
                            child: Center(
                              child: FractionallySizedBox(
                                widthFactor: _selfie ? 0.62 : 0.86,
                                child: AspectRatio(
                                  aspectRatio: _selfie ? 0.78 : 1.58, // CNIC card is 85.6 x 54 mm
                                  child: Container(
                                    decoration: BoxDecoration(
                                      border: Border.all(color: Colors.white, width: 3),
                                      borderRadius: _selfie ? BorderRadius.circular(200) : BorderRadius.circular(14),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 16,
                            right: 16,
                            bottom: 16,
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(10)),
                              child: Text(context.tr(_selfie ? 'selfie_tip' : 'cnic_tip'),
                                  textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                            ),
                          ),
                        ]),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(20),
                        child: SizedBox(
                          width: 76,
                          height: 76,
                          child: FloatingActionButton(
                            heroTag: 'doc-shutter',
                            shape: const CircleBorder(),
                            onPressed: _shooting ? null : _take,
                            child: _shooting ? const CircularProgressIndicator() : const Icon(Icons.camera_alt, size: 34),
                          ),
                        ),
                      ),
                    ]),
    );
  }
}

/// Screens 09-11 inside the agent's workspace: nothing sent, pending, rejected (with the reason) or approved.
class KycStatusCard extends ConsumerWidget {
  const KycStatusCard({super.key, required this.kyc, this.compact = false});
  final KycSubmission? kyc;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final s = kyc?.status;
    final (icon, color, title, body) = switch (s) {
      'pending' => (Icons.hourglass_top, c.warning, 'kyc_pending_title', 'kyc_pending_body'),
      'rejected' => (Icons.cancel_outlined, c.danger, 'kyc_rejected_title', 'kyc_rejected_body'),
      'approved' => (Icons.verified, c.success, 'kyc_approved_title', 'kyc_approved_body'),
      _ => (Icons.badge_outlined, c.primary, 'kyc_needed_title', 'kyc_needed_body'),
    };
    Future<void> start() async {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => KycFlowScreen(previous: kyc)));
      ref.invalidate(kycProvider);
    }

    return AppCard(
      borderColor: color.withValues(alpha: .5),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconCircle(icon: icon, color: color, size: compact ? 40 : 52),
          const SizedBox(width: 12),
          Expanded(child: Text(context.tr(title), style: Theme.of(context).textTheme.titleMedium)),
        ]),
        const SizedBox(height: 10),
        Text(context.tr(body), style: TextStyle(color: c.textSecondary, height: 1.35)),
        if (s == 'pending' && kyc != null) ...[
          const SizedBox(height: 8),
          Text(context.tr('submitted_on', {'date': dateTimeText(kyc!.submittedAt)}),
              style: TextStyle(color: c.textMuted, fontSize: 12)),
        ],
        if (s == 'rejected' && (kyc?.note ?? '').isNotEmpty) ...[
          const SizedBox(height: 10),
          InfoBanner(title: context.tr('admin_note'), text: kyc!.note!, icon: Icons.comment_outlined, color: c.danger),
        ],
        if (s == null || s == 'rejected') ...[
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: start,
            icon: const Icon(Icons.badge_outlined),
            label: Text(context.tr(s == 'rejected' ? 'resubmit_documents' : 'start_verification')),
          ),
        ],
      ]),
    );
  }
}

/// Screen 26: my identity check and its documents.
class KycDocumentsScreen extends ConsumerWidget {
  const KycDocumentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kyc = ref.watch(kycProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('kyc_documents'))),
      body: AsyncBody<KycSubmission?>(
        value: kyc,
        onRetry: () => ref.invalidate(kycProvider),
        data: (k) => RefreshIndicator(
          onRefresh: () async => ref.invalidate(kycProvider),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
            KycStatusCard(kyc: k),
            if (k != null) ...[
              SectionTitle(context.tr('submitted_details')),
              AppCard(
                child: Column(children: [
                  KeyValue(context.tr('business_name'), k.businessName ?? '-'),
                  KeyValue(context.tr('market_name'), k.marketName ?? '-'),
                  KeyValue(context.tr('cnic_number'), k.maskedCnic ?? '-'),
                  KeyValue(context.tr('submitted'), dateTimeText(k.submittedAt)),
                  if (k.reviewedAt != null) KeyValue(context.tr('reviewed'), dateTimeText(k.reviewedAt!)),
                ]),
              ),
              SectionTitle(context.tr('documents')),
              _DocThumbs(paths: k.documentPaths),
            ],
          ]),
        ),
      ),
    );
  }
}

class _DocThumbs extends ConsumerWidget {
  const _DocThumbs({required this.paths});
  final List<String> paths;
  @override
  Widget build(BuildContext context, WidgetRef ref) => FutureBuilder<List<String>>(
        future: ref.read(repoProvider).kycDocUrls(paths),
        builder: (context, snap) {
          if (!snap.hasData) return const SkeletonBox(height: 110, radius: 12);
          final urls = snap.data!;
          if (urls.isEmpty) return Text(context.tr('documents_removed'), style: TextStyle(color: context.c.textSecondary));
          return Wrap(spacing: 10, runSpacing: 10, children: [
            for (var i = 0; i < urls.length; i++)
              Column(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.network(urls[i], width: 104, height: 70, cacheWidth: 312, fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                          width: 104, height: 70, color: context.c.elevated, child: const Icon(Icons.image_not_supported))),
                ),
                const SizedBox(height: 4),
                Text(context.tr('doc_${paths[i].split('/').last.split('-').first}'),
                    style: TextStyle(fontSize: 11, color: context.c.textSecondary)),
              ]),
          ]);
        },
      );
}
