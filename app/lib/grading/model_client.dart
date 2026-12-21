import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../core/api_client.dart';
import '../core/env.dart';

/// One photo's result, from your model endpoint or from the demo grader.
class PhotoGrade {
  PhotoGrade({required this.probs, required this.grade, this.escalated = false, this.modelVersion,
      this.qualityScore, this.price, this.outlook, this.probsEstimated = false, this.raw = const {}});

  /// good / medium / moldy, summing to 1
  final Map<String, double> probs;
  final String grade;
  final bool escalated;
  final String? modelVersion;
  final double? qualityScore;
  /// {"low": int?, "high": int} per 40 kg, if the endpoint returned a price
  final Map<String, dynamic>? price;
  final Map<String, dynamic>? outlook;
  /// true when the reply had only a label, so the probabilities were filled in (1.0 for that grade)
  final bool probsEstimated;
  final Map<String, dynamic> raw;

  double get confidence => probs[grade] ?? 0;
}

/// Calls MODEL_API_URL with one photo (multipart/form-data, field MODEL_IMAGE_FIELD, JPEG).
/// Also sends today's grade A rate as form fields (rate_low / rate_high / rate_date and L / H) when the app knows
/// it, for an endpoint that also prices. See docs/MODEL_ENDPOINT.md for the replies it understands.
class ModelClient {
  static Future<PhotoGrade> gradePhoto(Uint8List jpeg, {int? rateLow, int? rateHigh, String? rateDate}) async {
    final req = http.MultipartRequest('POST', Uri.parse(Env.modelApiUrl))
      ..files.add(http.MultipartFile.fromBytes(Env.modelImageField, jpeg,
          filename: 'photo.jpg', contentType: MediaType('image', 'jpeg')));
    if (Env.modelApiKey.isNotEmpty) req.headers['Authorization'] = 'Bearer ${Env.modelApiKey}';
    req.headers['Accept'] = 'application/json';
    if (rateLow != null && rateHigh != null) {
      req.fields.addAll({'rate_low': '$rateLow', 'rate_high': '$rateHigh', 'L': '$rateLow', 'H': '$rateHigh',
        if (rateDate != null) 'rate_date': rateDate});
    }
    http.Response res;
    try {
      res = await http.Response.fromStream(await req.send().timeout(Duration(seconds: Env.modelTimeoutSeconds)));
    } on TimeoutException {
      throw ApiException('MODEL_TIMEOUT');
    } on SocketException {
      throw ApiException('MODEL_UNREACHABLE');
    } on http.ClientException {
      throw ApiException('MODEL_UNREACHABLE');
    }
    dynamic body;
    try {
      body = jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      body = null;
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException('MODEL_ERROR', {'status': res.statusCode, 'detail': _errorText(body, res.body)}, res.statusCode);
    }
    if (body is! Map) throw ApiException('MODEL_BAD_REPLY', {'detail': 'not a JSON object'});
    return parseModelReply(Map<String, dynamic>.from(body));
  }

  static String _errorText(dynamic body, String text) {
    if (body is Map) {
      final d = body['detail'] ?? body['error'] ?? body['message'];
      if (d != null) return d is String ? d : jsonEncode(d);
    }
    return text.length > 200 ? text.substring(0, 200) : text;
  }
}

// ----------------------------------------------------------------------------------------------- reply parsing
const _gradeAliases = {
  'good': 'good', 'a': 'good', 'grade_a': 'good', 'gradea': 'good', 'g': 'good', '0': 'good',
  'medium': 'medium', 'b': 'medium', 'grade_b': 'medium', 'gradeb': 'medium', 'm': 'medium', 'mid': 'medium', '1': 'medium',
  'moldy': 'moldy', 'mouldy': 'moldy', 'mold': 'moldy', 'mould': 'moldy', 'c': 'moldy', 'grade_c': 'moldy',
  'gradec': 'moldy', 'bad': 'moldy', '2': 'moldy',
};

String? gradeKey(Object? v) {
  if (v == null) return null;
  final s = v.toString().trim().toLowerCase().replaceAll(' ', '_').replaceAll('-', '_');
  return _gradeAliases[s] ?? _gradeAliases[s.split('(').first.trim()];
}

Object? _find(Map<String, dynamic> m, List<String> keys) {
  for (final k in keys) {
    for (final e in m.entries) {
      if (e.key.toLowerCase() == k && e.value != null) return e.value;
    }
  }
  return null;
}

double? _num(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);

Map<String, double>? _parseProbs(Object? v) {
  final out = <String, double>{};
  if (v is Map) {
    for (final e in v.entries) {
      final g = gradeKey(e.key);
      final p = _num(e.value);
      if (g != null && p != null) out[g] = (out[g] ?? 0) + p;
    }
  } else if (v is List && v.length == 3 && v.every((x) => _num(x) != null)) {
    out.addAll({'good': _num(v[0])!, 'medium': _num(v[1])!, 'moldy': _num(v[2])!});
  }
  if (out.isEmpty) return null;
  for (final g in const ['good', 'medium', 'moldy']) {
    out.putIfAbsent(g, () => 0);
  }
  var sum = out.values.fold<double>(0, (a, b) => a + b);
  if (sum > 1.5) {                                     // percentages
    out.updateAll((_, p) => p / 100);
    sum /= 100;
  }
  if (sum <= 0 || out.values.any((p) => p < 0)) return null;
  out.updateAll((_, p) => p / sum);
  return out;
}

Map<String, dynamic>? _parsePrice(Map<String, dynamic> m) {
  int? asInt(Object? v) => _num(v)?.round();
  final p = _find(m, ['price_today', 'price', 'price_range', 'price_estimate', 'fair_price']);
  if (p is Map) {
    final pm = Map<String, dynamic>.from(p);
    final low = asInt(_find(pm, ['low', 'price_low', 'min', 'from']));
    final high = asInt(_find(pm, ['high', 'price_high', 'max', 'to']));
    if (high != null) return {'low': low, 'high': high};
  }
  final low = asInt(_find(m, ['price_low', 'low_price']));
  final high = asInt(_find(m, ['price_high', 'high_price']));
  if (high != null) return {'low': low, 'high': high};
  return null;
}

/// Reads the endpoint's JSON. It accepts, at the top level or under "result" / "data" / "prediction":
///   probabilities : {"good": .., "medium": .., "moldy": ..}  (also A/B/C, Good/Medium/Moldy, percentages)
///                   or a list [good, medium, moldy]; key probabilities / probs / probas / scores / softmax
///   grade         : "good" | "Medium" | "C" ...; key grade / label / class / prediction / predicted_class
///   model_version, quality_score, escalated (checked_by_referee), price_today {low, high}, outlook_3_months
/// Probabilities are needed for the quality score and the price; with only a label the grade counts as 100 %.
PhotoGrade parseModelReply(Map<String, dynamic> reply) {
  var m = reply;
  for (final k in const ['result', 'data', 'prediction', 'output']) {
    final inner = reply[k];
    if (inner is Map && (inner.keys.any((x) => const {'grade', 'label', 'probabilities', 'probs', 'class', 'scores'}
        .contains(x.toString().toLowerCase())))) {
      m = {...reply, ...Map<String, dynamic>.from(inner)};
      break;
    }
  }
  var probs = _parseProbs(_find(m, ['probabilities', 'probs', 'probas', 'class_probabilities', 'scores', 'softmax',
    'grade_probabilities', 'confidences']));
  final labelValue = _find(m, ['grade', 'label', 'class', 'prediction', 'predicted_class', 'grade_name', 'class_name']);
  var grade = labelValue is Map ? null : gradeKey(labelValue);
  var estimated = false;
  if (probs == null) {
    if (grade == null) {
      throw ApiException('MODEL_BAD_REPLY', {'detail': 'no grade or probabilities in the reply'});
    }
    probs = {'good': 0, 'medium': 0, 'moldy': 0, grade: 1.0};
    estimated = true;
  }
  grade ??= (probs.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
  final version = _find(m, ['model_version', 'version', 'model', 'pipeline_version']);
  final outlook = _find(m, ['outlook_3_months', 'outlook']);
  return PhotoGrade(
    probs: probs,
    grade: grade,
    escalated: _find(m, ['escalated', 'checked_by_referee', 'referee_used', 'used_referee']) == true,
    modelVersion: version is String ? version : null,
    qualityScore: _num(_find(m, ['quality_score', 'q', 'quality'])),
    price: _parsePrice(m),
    outlook: outlook is Map ? Map<String, dynamic>.from(outlook) : null,
    probsEstimated: estimated,
    raw: reply,
  );
}

// ----------------------------------------------------------------------------------------------- combining photos
/// FR-32 / Eq. 4.1: the listing's probabilities are the mean over its photos; the grade is the most likely one;
/// Q = 10 x (pGood + 0.67 pMedium). Flags as in the v2 pipeline: low confidence below 0.60, mold warning at
/// pMoldy >= 0.25, and photos that disagree.
class CombinedGrade {
  CombinedGrade(this.photos, {required this.demo}) {
    final n = photos.length;
    probs = {
      for (final g in const ['good', 'medium', 'moldy'])
        g: photos.fold<double>(0, (s, p) => s + (p.probs[g] ?? 0)) / n,
    };
    grade = (probs.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    final q = 10 * ((probs['good'] ?? 0) + 0.67 * (probs['medium'] ?? 0));
    qualityScore = (n == 1 && photos.first.qualityScore != null && !photos.first.probsEstimated)
        ? photos.first.qualityScore!.clamp(0, 10).toDouble()
        : (q * 10).round() / 10;
    flags = {
      'low_confidence': (probs[grade] ?? 0) < 0.60,
      'mold_warning': (probs['moldy'] ?? 0) >= 0.25,
      'photos_disagree': photos.map((p) => p.grade).toSet().length > 1,
      if (demo) 'demo': true,
      if (photos.any((p) => p.probsEstimated)) 'probabilities_estimated': true,
    };
    modelVersion = photos.map((p) => p.modelVersion).whereType<String>().firstOrNull ??
        (demo ? 'demo-grader' : 'model-api');
  }

  final List<PhotoGrade> photos;
  final bool demo;
  late final Map<String, double> probs;
  late final String grade;
  late final double qualityScore;
  late final Map<String, bool> flags;
  late final String modelVersion;

  List<Map<String, dynamic>> get samplePredictions => [
        for (var i = 0; i < photos.length; i++)
          {
            'photo': i + 1,
            'grade': photos[i].grade,
            'confidence': (photos[i].confidence * 1000).round() / 1000,
            'escalated': photos[i].escalated,
            'checked_by_referee': photos[i].escalated,
            'probabilities': photos[i].probs.map((k, v) => MapEntry(k, (v * 10000).round() / 10000)),
          },
      ];

  /// The same JSON the grading service returned (DIR-03), so the screens read it the same way.
  Map<String, dynamic> toReply({int? latencyMs}) => {
        'grade': grade,
        'quality_score': qualityScore,
        'probabilities': probs.map((k, v) => MapEntry(k, (v * 10000).round() / 10000)),
        'flags': flags,
        'sample_results': samplePredictions,
        'model_version': modelVersion,
        if (latencyMs != null) 'latency_ms': latencyMs,
      };
}
