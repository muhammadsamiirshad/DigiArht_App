import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../../core/photo_check.dart';
import '../../core/theme.dart';
import '../../grading/grading_api.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';

/// A photo as the camera saved it ([original], sent to the grading API unchanged) and a smaller copy
/// ([bytes], for the screen, the photo checks and the copy kept with the listing).
class CapturedPhoto {
  CapturedPhoto(this.original, this.bytes, this.capturedAt, this.deviceModel);
  final Uint8List original;
  final Uint8List bytes;
  final DateTime capturedAt;
  final String? deviceModel;
}

/// UC-03, wireframe (a): the live camera only (FR-07: no gallery), a frame for the handful, a level that
/// shows when the phone is held flat (the training photos were taken level), a counter of photos left
/// (FR-08), and a check of each photo before it is accepted (FR-09). Returns the photos, or null.
class CaptureScreen extends ConsumerStatefulWidget {
  const CaptureScreen({super.key, this.listingId, this.photoCount});
  final String? listingId;
  /// How many photos to take; default: the photos_required setting.
  final int? photoCount;

  @override
  ConsumerState<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends ConsumerState<CaptureScreen> with WidgetsBindingObserver {
  CameraController? _cam;
  Object? _error;
  final List<CapturedPhoto> _photos = [];
  bool _shooting = false;
  int _required = 3;
  int _maxSide = 1600;
  double _tolerance = 8;
  Map<String, dynamic>? _checks;
  String? _deviceModel;
  // level (wireframe a)
  StreamSubscription<AccelerometerEvent>? _accel;
  double _tiltDeg = 0, _bx = 0, _by = 0;
  bool _hasSensor = false;
  List<String>? _lastRejection;

  bool get _level => !_hasSensor || _tiltDeg <= _tolerance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
    _accel = accelerometerEventStream(samplingPeriod: SensorInterval.uiInterval).listen((e) {
      final g = math.sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
      if (g < 1) return;
      final tilt = math.acos((e.z.abs() / g).clamp(0.0, 1.0)) * 180 / math.pi;
      if (!mounted) return;
      setState(() {
        _hasSensor = true;
        _tiltDeg = tilt;
        _bx = (e.x / g).clamp(-1.0, 1.0);
        _by = (e.y / g).clamp(-1.0, 1.0);
      });
    }, onError: (_) {});
  }

  ResolutionPreset _preset(String? name) => switch (name) {
        'high' => ResolutionPreset.high,
        'ultraHigh' => ResolutionPreset.ultraHigh,
        'max' => ResolutionPreset.max,
        'veryHigh' => ResolutionPreset.veryHigh,
        _ => ResolutionPreset.max, // full camera resolution: the grading API was validated on unresized photos
      };

  Future<void> _start() async {
    try {
      final cfg = await ref.read(appConfigProvider.future);
      _required = widget.photoCount ?? (cfg['photos_required'] as num?)?.toInt() ?? 3;
      _maxSide = (cfg['upload_max_side'] as num?)?.toInt() ?? 1600;
      _tolerance = (cfg['level_tolerance_deg'] as num?)?.toDouble() ?? 8;
      _checks = (cfg['photo_checks'] as Map?)?.cast<String, dynamic>();
      try {
        final info = await DeviceInfoPlugin().androidInfo;
        _deviceModel = '${info.manufacturer} ${info.model}';
      } catch (_) {}
      final cams = await availableCameras();
      final back = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
      final c = CameraController(back, _preset(cfg['capture_preset'] as String?),
          enableAudio: false, imageFormatGroup: ImageFormatGroup.jpeg);
      await c.initialize();
      try {
        await c.setFlashMode(FlashMode.off);
      } catch (_) {}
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _cam;
    if (c == null || !c.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      c.dispose();
      setState(() => _cam = null);
    } else if (state == AppLifecycleState.resumed) {
      _start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _accel?.cancel();
    _cam?.dispose();
    super.dispose();
  }

  Future<void> _shoot() async {
    final c = _cam;
    if (c == null || _shooting || !_level || _photos.length >= _required) return;
    setState(() {
      _shooting = true;
      _lastRejection = null;
    });
    try {
      final file = await c.takePicture();
      var original = await file.readAsBytes();
      if (original.length > GradingApi.maxUploadBytes) {
        original = await GradingApi.shrinkForUpload(original);   // rare: very high-resolution cameras
      }
      // smaller copy for the screen, the photo checks and storage (longest side about _maxSide)
      final side = (_maxSide * 0.75).round();
      final bytes = await FlutterImageCompress.compressWithList(original,
          minWidth: side, minHeight: side, quality: 85, format: CompressFormat.jpeg);
      final reasons = await PhotoCheck.run(bytes, _checks);
      if (reasons.isNotEmpty) {
        setState(() => _lastRejection = reasons);          // FR-09: ask for a retake
        return;
      }
      setState(() => _photos.add(CapturedPhoto(original, bytes, DateTime.now(), _deviceModel)));
      if (_photos.length == _required && mounted) Navigator.of(context).pop(_photos);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _shooting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _cam;
    final left = _required - _photos.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(context.tr('photo_n_of_m',
            {'n': _photos.length + 1 > _required ? _required : _photos.length + 1, 'm': _required})),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Text(context.tr('photos_left', {'n': left}), style: const TextStyle(color: Colors.white70)),
            ),
          ),
        ],
      ),
      body: _error != null
          ? ErrorView(error: _error!, onRetry: () {
              setState(() => _error = null);
              _start();
            })
          : c == null || !c.value.isInitialized
              ? const Loading()
              : Column(children: [
                  Expanded(
                    child: Stack(fit: StackFit.expand, children: [
                      Center(child: CameraPreview(c)),
                      // the models use the centre 70% of the photo: keep the handful inside the circle
                      IgnorePointer(
                        child: Center(
                          child: FractionallySizedBox(
                            widthFactor: 0.7,
                            child: AspectRatio(
                              aspectRatio: 1,
                              child: Container(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(color: _level ? Colors.greenAccent : Colors.amberAccent, width: 3),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (_hasSensor) Positioned(top: 16, right: 16, child: _LevelBubble(bx: _bx, by: _by, level: _level)),
                      // FR-07: live camera only, never the gallery (screen 32)
                      Positioned(
                        top: 16,
                        left: 16,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.no_photography_outlined, color: Colors.white70, size: 16),
                            const SizedBox(width: 6),
                            Text(context.tr('gallery_locked'), style: const TextStyle(color: Colors.white, fontSize: 12)),
                          ]),
                        ),
                      ),
                      Positioned(
                        top: 56,
                        left: 16,
                        child: Row(children: [
                          for (var i = 0; i < _required; i++)
                            Container(
                              margin: const EdgeInsets.only(right: 6),
                              width: 28,
                              height: 6,
                              decoration: BoxDecoration(
                                color: i < _photos.length ? Colors.greenAccent : Colors.white30,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                        ]),
                      ),
                      Positioned(
                        left: 16,
                        right: 16,
                        bottom: 16,
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: _lastRejection != null ? Colors.red.shade800.withValues(alpha: 0.9) : Colors.black54,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            _lastRejection != null
                                ? context.tr('photo_rejected_retake',
                                    {'reasons': _lastRejection!.map((r) => context.tr('photo_$r')).join(', ')})
                                : _level
                                    ? context.tr('capture_tip')
                                    : context.tr('hold_level'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white, fontSize: 15),
                          ),
                        ),
                      ),
                    ]),
                  ),
                  SizedBox(
                    height: 120,
                    child: Row(children: [
                      const SizedBox(width: 16),
                      Expanded(
                        child: ListView(scrollDirection: Axis.horizontal, children: [
                          for (var i = 0; i < _photos.length; i++)
                            Padding(
                              padding: const EdgeInsets.all(6),
                              child: Stack(children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.memory(_photos[i].bytes, width: 64, height: 64, cacheWidth: 192, fit: BoxFit.cover),
                                ),
                                Positioned(
                                  right: 0,
                                  top: 0,
                                  child: InkWell(
                                    onTap: () => setState(() => _photos.removeAt(i)),
                                    child: const CircleAvatar(radius: 11, child: Icon(Icons.close, size: 14)),
                                  ),
                                ),
                              ]),
                            ),
                        ]),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: SizedBox(
                          width: 76,
                          height: 76,
                          child: FloatingActionButton(
                            heroTag: 'shutter',
                            tooltip: context.tr('take_photo'),
                            backgroundColor: _level ? null : context.c.textSecondary,
                            onPressed: (_shooting || !_level) ? null : _shoot,
                            shape: const CircleBorder(),
                            child: _shooting ? const CircularProgressIndicator() : const Icon(Icons.camera_alt, size: 34),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ]),
    );
  }
}

/// A spirit level: the dot sits in the middle ring when the phone is flat.
class _LevelBubble extends StatelessWidget {
  const _LevelBubble({required this.bx, required this.by, required this.level});
  final double bx, by;
  final bool level;

  @override
  Widget build(BuildContext context) {
    const size = 72.0;
    final color = level ? Colors.greenAccent : Colors.amberAccent;
    return Semantics(
      label: level ? context.tr('level_ok') : context.tr('hold_level'),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black45, border: Border.all(color: Colors.white54)),
        child: Stack(children: [
          Center(child: Container(width: 24, height: 24, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white70)))),
          Align(
            alignment: Alignment((-bx * 2.5).clamp(-1.0, 1.0), (by * 2.5).clamp(-1.0, 1.0)),
            child: Container(width: 16, height: 16, decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
          ),
        ]),
      ),
    );
  }
}
