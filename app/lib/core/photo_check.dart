import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// FR-09 / Fig. 4.5 "Check image (blur, darkness)" on the phone, before upload.
/// It looks at the centre 70% of the photo (the part the grading API uses), longest side scaled to 512 px,
/// grey: mean brightness, share of over-exposed pixels, and the variance of the Laplacian (sharpness).
/// The grading API checks again and answers 400 with the reason, so a phone cannot skip it.
class PhotoCheck {
  static const defaults = {'min_side': 480.0, 'dark_mean_min': 35.0, 'bright_frac_max': 0.40, 'blur_var_min': 20.0};

  /// Returns the reasons the photo fails (empty = accepted): too_small, too_dark, too_bright, blurred.
  static Future<List<String>> run(Uint8List jpeg, Map<String, dynamic>? limits) =>
      compute(_check, {'jpeg': jpeg, 'limits': {...defaults, ...?limits?.map((k, v) => MapEntry(k, (v as num).toDouble()))}});

  static List<String> _check(Map<String, dynamic> a) {
    final limits = Map<String, double>.from(a['limits'] as Map);
    final im = img.decodeJpg(a['jpeg'] as Uint8List);
    if (im == null) return ['unreadable'];
    final reasons = <String>[];
    if ((im.width < im.height ? im.width : im.height) < limits['min_side']!) reasons.add('too_small');
    final cw = (im.width * 0.7).floor(), ch = (im.height * 0.7).floor();
    var region = img.copyCrop(im, x: (im.width - cw) ~/ 2, y: (im.height - ch) ~/ 2, width: cw, height: ch);
    final scale = 512 / (cw > ch ? cw : ch);
    if (scale < 1) {
      region = img.copyResize(region, width: (cw * scale).round(), height: (ch * scale).round(),
          interpolation: img.Interpolation.linear);
    }
    final w = region.width, h = region.height;
    final g = List<double>.filled(w * h, 0);
    var sum = 0.0, bright = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final p = region.getPixel(x, y);
        final v = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b).roundToDouble();
        g[y * w + x] = v;
        sum += v;
        if (v >= 250) bright++;
      }
    }
    final mean = sum / (w * h);
    var lapSum = 0.0, lapSq = 0.0, n = 0;
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final i = y * w + x;
        final l = g[i - 1] + g[i + 1] + g[i - w] + g[i + w] - 4 * g[i];
        lapSum += l;
        lapSq += l * l;
        n++;
      }
    }
    final lapVar = n == 0 ? 0.0 : lapSq / n - (lapSum / n) * (lapSum / n);
    if (mean < limits['dark_mean_min']!) reasons.add('too_dark');
    if (bright / (w * h) > limits['bright_frac_max']!) reasons.add('too_bright');
    if (lapVar < limits['blur_var_min']!) reasons.add('blurred');
    return reasons;
  }
}
