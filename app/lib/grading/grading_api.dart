import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../core/api_client.dart';
import '../core/env.dart';

/// Client for the DigiArht grading API (api_version digiarht-api-1).
///
///   POST {MODEL_API_URL}/digiarht/grade   multipart: image (+ rate_low, rate_high, rate_date), header X-API-Key
///   GET  {MODEL_API_URL}/digiarht/health  no key; also wakes a sleeping server
///
/// Photos are sent exactly as the camera saved them (no crop, resize or rotation): the server was validated on
/// unchanged photos and crops the centre itself.
class GradingApi {
  static const maxUploadBytes = 15 * 1024 * 1024;

  /// Re-encodes a photo that is over the upload limit: JPEG quality 92, at most 4000 x 3000, upright.
  static Future<Uint8List> shrinkForUpload(Uint8List jpeg) =>
      FlutterImageCompress.compressWithList(jpeg, minWidth: 4000, minHeight: 3000, quality: 92, keepExif: false);

  static Uri _uri(String path) => Uri.parse('${Env.modelBaseUrl}$path');

  /// One photo -> its grade (and today's price range when both rates are given).
  /// Retries a 503 (models loading) after Retry-After, up to 3 times, a timeout or 5xx once, and a 413 (too
  /// large) once after re-encoding the JPEG at quality 92, as the API's guide asks.
  static Future<PhotoGrade> grade(Uint8List jpeg, {int? rateLow, int? rateHigh, DateTime? rateDate}) async {
    if (!Env.modelConnected) throw ApiException('MODEL_NOT_CONFIGURED');
    var serverErrorsLeft = 1;
    var reencoded = false;
    for (var attempt = 0; attempt < 4; attempt++) {
      final req = http.MultipartRequest('POST', _uri('/digiarht/grade'))
        ..headers['X-API-Key'] = Env.modelApiKey
        ..headers['Accept'] = 'application/json'
        ..files.add(http.MultipartFile.fromBytes('image', jpeg,
            filename: 'photo.jpg', contentType: MediaType('image', 'jpeg')));
      if (rateLow != null && rateHigh != null) {
        req.fields['rate_low'] = '$rateLow';
        req.fields['rate_high'] = '$rateHigh';
        if (rateDate != null) req.fields['rate_date'] = _ymd(rateDate);
      }

      http.Response res;
      try {
        res = await http.Response.fromStream(await req.send().timeout(Duration(seconds: Env.modelTimeoutSeconds)));
      } on TimeoutException {
        if (serverErrorsLeft-- > 0) continue;
        throw ApiException('MODEL_TIMEOUT');
      } on SocketException {
        throw ApiException('MODEL_UNREACHABLE');
      } on http.ClientException {
        if (serverErrorsLeft-- > 0) continue;
        throw ApiException('MODEL_UNREACHABLE');
      }

      final body = _json(res);
      switch (res.statusCode) {
        case 200:
          if (body is! Map) throw ApiException('MODEL_BAD_REPLY');
          return PhotoGrade.fromApi(Map<String, dynamic>.from(body));
        case 503:
          final wait = int.tryParse(res.headers['retry-after'] ?? '') ?? 10;
          if (attempt < 3) {
            await Future<void>.delayed(Duration(seconds: wait.clamp(1, 60)));
            continue;
          }
          throw ApiException('MODEL_STARTING');
        case 400:
          throw ApiException('MODEL_REJECTED', {'detail': _detail(body) ?? ''}, 400);
        case 401:
        case 403:
          throw ApiException('MODEL_AUTH', const {}, res.statusCode);   // wrong or missing MODEL_API_KEY
        case 413:
          if (!reencoded) {
            reencoded = true;
            jpeg = await shrinkForUpload(jpeg);
            attempt--;
            continue;
          }
          throw ApiException('PHOTO_TOO_LARGE', const {}, 413);
        default:
          if (res.statusCode >= 500 && serverErrorsLeft-- > 0) continue;
          throw ApiException('MODEL_ERROR', {'status': res.statusCode, 'detail': _detail(body) ?? ''}, res.statusCode);
      }
    }
    throw ApiException('MODEL_STARTING');
  }

  /// GET /digiarht/health. Returns ready / loading, or null when the server cannot be reached.
  static Future<ApiHealth?> health({Duration timeout = const Duration(seconds: 60)}) async {
    if (!Env.modelConnected) return null;
    try {
      final res = await http.get(_uri('/digiarht/health')).timeout(timeout);
      final body = _json(res);
      if (body is! Map) return null;
      return ApiHealth(Map<String, dynamic>.from(body));
    } catch (_) {
      return null;
    }
  }

  static Object? _json(http.Response res) {
    try {
      return jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      return null;
    }
  }

  static String? _detail(Object? body) {
    if (body is Map && body['detail'] != null) {
      final d = body['detail'];
      return d is String ? d : jsonEncode(d);
    }
    return null;
  }

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class ApiHealth {
  ApiHealth(this.raw);
  final Map<String, dynamic> raw;
  bool get ready => raw['ready'] == true;
  bool get loading => raw['loading'] == true;
  String? get apiVersion => raw['api_version'] as String?;
  String? get weightsTag => raw['weights_tag'] as String?;
}

/// One photo's result from POST /digiarht/grade.
class PhotoGrade {
  PhotoGrade({
    required this.probs,
    required this.grade,
    this.qualityScore,
    this.uncertain = false,
    this.moldWarning = false,
    this.notes = const [],
    this.price,
    this.outlook,
    this.version,
  });

  /// good / medium / moldy, summing to 1
  final Map<String, double> probs;
  final String grade;
  final double? qualityScore;
  final bool uncertain;
  final bool moldWarning;

  /// Disclaimers the API requires to be shown (top-level "notes").
  final List<String> notes;

  /// price.price_today {low (null = no lower limit), high, text}, or null when no rate was sent
  final Map<String, dynamic>? price;
  final Map<String, dynamic>? outlook;
  final String? version;

  double get confidence => probs[grade] ?? 0;

  factory PhotoGrade.fromApi(Map<String, dynamic> m) {
    final grade = _gradeKey(m['grade']);
    final probs = _probs(m['probs']);
    if (grade == null || probs == null) throw ApiException('MODEL_BAD_REPLY');
    final price = m['price'] is Map ? Map<String, dynamic>.from(m['price'] as Map) : null;
    final today = price?['price_today'] is Map ? Map<String, dynamic>.from(price!['price_today'] as Map) : null;
    final outlook = price?['outlook_3_months'] is Map ? Map<String, dynamic>.from(price!['outlook_3_months'] as Map) : null;
    return PhotoGrade(
      probs: probs,
      grade: grade,
      qualityScore: (m['quality_score'] as num?)?.toDouble(),
      uncertain: m['uncertain'] == true,
      moldWarning: m['mold_warning'] == true,
      notes: ((m['notes'] as List?) ?? const []).whereType<String>().toList(),
      price: today,
      outlook: outlook,
      version: m['api_version'] as String?,
    );
  }

  static String? _gradeKey(Object? v) => switch (v?.toString().toLowerCase()) {
        'good' || 'a' => 'good',
        'medium' || 'b' => 'medium',
        'moldy' || 'c' => 'moldy',
        _ => null,
      };

  static Map<String, double>? _probs(Object? v) {
    if (v is! Map) return null;
    final out = <String, double>{'good': 0, 'medium': 0, 'moldy': 0};
    for (final e in v.entries) {
      final g = _gradeKey(e.key);
      if (g != null && e.value is num) out[g] = (e.value as num).toDouble();
    }
    final sum = out.values.fold<double>(0, (a, b) => a + b);
    if (sum <= 0) return null;
    return out.map((k, p) => MapEntry(k, p / sum));
  }
}

/// FR-32 / Eq. 4.1: a listing's probabilities are the mean over its photos; the grade is the most likely one;
/// Q = 10 x (pGood + 0.67 pMedium). A grade is uncertain when any photo was uncertain or the mean confidence is
/// below 0.60; mold is flagged when any photo flagged it or the mean pMoldy reaches 0.25.
class CombinedGrade {
  CombinedGrade(this.photos) : assert(photos.isNotEmpty) {
    final n = photos.length;
    probs = {
      for (final g in const ['good', 'medium', 'moldy'])
        g: photos.fold<double>(0, (s, p) => s + (p.probs[g] ?? 0)) / n,
    };
    grade = (probs.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    final q = 10 * ((probs['good'] ?? 0) + 0.67 * (probs['medium'] ?? 0));
    qualityScore = (q * 10).round() / 10;
    flags = {
      'low_confidence': photos.any((p) => p.uncertain) || (probs[grade] ?? 0) < 0.60,
      'mold_warning': photos.any((p) => p.moldWarning) || (probs['moldy'] ?? 0) >= 0.25,
      'photos_disagree': photos.map((p) => p.grade).toSet().length > 1,
    };
    notes = [
      for (final p in photos)
        for (final note in p.notes) note,
    ].toSet().toList();
    outlook = photos.map((p) => p.outlook).whereType<Map<String, dynamic>>().firstOrNull;
    modelVersion = photos.map((p) => p.version).whereType<String>().firstOrNull ?? 'digiarht-api';
  }

  final List<PhotoGrade> photos;
  late final Map<String, double> probs;
  late final String grade;
  late final double qualityScore;
  late final Map<String, bool> flags;
  late final List<String> notes;
  late final Map<String, dynamic>? outlook;
  late final String modelVersion;

  List<Map<String, dynamic>> get samplePredictions => [
        for (var i = 0; i < photos.length; i++)
          {
            'photo': i + 1,
            'grade': photos[i].grade,
            'confidence': (photos[i].confidence * 1000).round() / 1000,
            'uncertain': photos[i].uncertain,
            'mold_warning': photos[i].moldWarning,
            'probabilities': photos[i].probs.map((k, v) => MapEntry(k, (v * 10000).round() / 10000)),
          },
      ];

  Map<String, dynamic> toReply({int? latencyMs}) => {
        'grade': grade,
        'quality_score': qualityScore,
        'probabilities': probs.map((k, v) => MapEntry(k, (v * 10000).round() / 10000)),
        'flags': flags,
        'notes': notes,
        'sample_results': samplePredictions,
        'model_version': modelVersion,
        if (latencyMs != null) 'latency_ms': latencyMs,
      };
}
