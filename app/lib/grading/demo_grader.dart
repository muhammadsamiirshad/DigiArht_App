import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'model_client.dart';

/// Stands in for the grading model until MODEL_API_URL is set, so the whole app can be shown.
///
/// It is NOT a model. Every result is marked demo (version "demo-grader", flag demo = true, shown as DEMO).
/// It switches off by itself when an endpoint is configured.
///
/// Modes (Settings → Demo grading), so a demo can show every grade:
///   * colour: looks at the colour of the centre of the photo (yellow and bright -> good, dull -> medium,
///     dark or grey -> moldy), after balancing the light so indoor photos are not all "moldy";
///   * cycle: Good, then Medium, then Moldy, one grade per listing;
///   * good / medium / moldy: always that grade.
class DemoGrader {
  static const version = 'demo-grader';
  static const modes = ['colour', 'cycle', 'good', 'medium', 'moldy'];

  /// set from the saved setting at start-up and by the Settings screen
  static String mode = 'cycle';
  static int _cycle = 0;

  /// The grade the demo gives to the next listing (null = from the photo colours). Call once per listing.
  static String? nextTarget() {
    switch (mode) {
      case 'good':
      case 'medium':
      case 'moldy':
        return mode;
      case 'cycle':
        final g = const ['good', 'medium', 'moldy'][_cycle % 3];
        _cycle++;
        return g;
      default:
        return null;
    }
  }

  static Future<PhotoGrade> gradePhoto(Uint8List jpeg, {String? target}) async {
    final probs = target != null ? _targetProbs(target, jpeg.length) : await compute(_colourProbs, jpeg);
    final grade = (probs.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    await Future<void>.delayed(const Duration(milliseconds: 600)); // feels like a network call
    return PhotoGrade(probs: probs, grade: grade, modelVersion: version, raw: const {'demo': true});
  }

  /// Plausible probabilities for a chosen grade, slightly different for each photo.
  static Map<String, double> _targetProbs(String g, int seed) {
    final r = math.Random(seed);
    double j() => (r.nextDouble() - 0.5) * 0.08;
    final p = switch (g) {
      'good' => [0.86 + j(), 0.10 + j() / 2, 0.04],
      'medium' => [0.16 + j() / 2, 0.74 + j(), 0.10],
      _ => [0.05, 0.17 + j() / 2, 0.78 + j()],
    };
    final s = p.fold<double>(0, (a, b) => a + b);
    return {'good': p[0] / s, 'medium': p[1] / s, 'moldy': p[2] / s};
  }

  static Map<String, double> _colourProbs(Uint8List jpeg) {
    final im = img.decodeJpg(jpeg);
    if (im == null) return {'good': 0.34, 'medium': 0.33, 'moldy': 0.33};
    final cw = (im.width * 0.7).floor(), ch = (im.height * 0.7).floor();
    final c = img.copyResize(img.copyCrop(im, x: (im.width - cw) ~/ 2, y: (im.height - ch) ~/ 2, width: cw, height: ch),
        width: 64, height: 64);
    // brightness of the photo, to balance indoor light (grey-world, brightness only)
    var mean = 0.0;
    for (final p in c) {
      mean += (p.r + p.g + p.b) / (3 * 255);
    }
    mean /= c.width * c.height;
    final gain = mean < 0.05 ? 1.0 : (0.55 / mean).clamp(0.6, 2.5);
    var sumV = 0.0, sumS = 0.0, sumYellow = 0.0, dark = 0;
    for (final p in c) {
      final r = (p.r / 255 * gain).clamp(0.0, 1.0), g = (p.g / 255 * gain).clamp(0.0, 1.0),
          b = (p.b / 255 * gain).clamp(0.0, 1.0);
      final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b));
      sumV += mx;
      sumS += mx == 0 ? 0 : (mx - mn) / mx;
      sumYellow += mx == 0 ? 0 : (((r + g) / 2 - b) / mx).clamp(0.0, 1.0);
      if (mx < 0.25) dark++;
    }
    final n = c.width * c.height;
    final s = sumS / n, y = sumYellow / n, darkShare = dark / n, v = sumV / n;
    // yellow and saturated -> good; some yellow -> medium; grey, dark spots -> moldy
    final good = 9 * (y - 0.32) + 3 * (s - 0.35);
    final medium = 0.8 - 7 * (y - 0.22).abs();
    final moldy = 6 * (0.15 - y) + 6 * (darkShare - 0.15) + 2 * (0.45 - v);
    final exps = [good, medium, moldy].map((x) => math.exp(x.clamp(-20.0, 20.0))).toList();
    final sum = exps.reduce((a, b) => a + b);
    return {'good': exps[0] / sum, 'medium': exps[1] / sum, 'moldy': exps[2] / sum};
  }
}
