import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;

/// The price service (UC-04, FR-12, FR-13, FR-33, NFR-12), the same rules as price_rules.py / price_engine.py
/// (domain expert, December 2026). Changing a constant needs new expert evidence and a note in PRICE_METHOD.md.
///
///   Grade A (good)   : L ............ H              (today's Okara grade A rate, PKR per 40 kg)
///   Grade B (medium) : 0.78 x L ..... L - 1
///   Grade C (moldy)  : below 0.78 x L, no lower limit
///   Quality score    : Q = 10 x (1 pA + 0.67 pB + 0 pC)          (design document Eq. 4.1)
///   Below 60 % confidence the range covers the two most likely grades.
class PriceRules {
  static const bLowFactor = 0.78;
  static const weights = {'good': 1.0, 'medium': 0.67, 'moldy': 0.0};
  static const confidenceThreshold = 0.60;
  static const staleAfterDays = 2;
  static const version = 'price-rules-v1';
  static const order = ['good', 'medium', 'moldy'];

  static double qualityScore(Map<String, double> p) =>
      (10 * weights.entries.fold<double>(0, (s, e) => s + e.value * (p[e.key] ?? 0)) * 10).round() / 10;

  /// (low, high) per 40 kg; low == null means "no lower limit".
  static (int?, int) band(String grade, num low, num high) {
    final bLow = (bLowFactor * low).round();
    return switch (grade) {
      'good' => (low.round(), high.round()),
      'medium' => (bLow, low.round() - 1),
      _ => (null, bLow - 1),
    };
  }
}

/// The 3-month seasonal outlook (outlook-v1): average monthly price change at Okara, AMIS 2018-2026.
class Outlook {
  Outlook(this.m)
      : version = m['version'] as String,
        profile = (m['monthly_mean_log_change'] as Map).map((k, v) => MapEntry(int.parse(k as String), (v as num).toDouble()));
  final Map<String, dynamic> m;
  final String version;
  final Map<int, double> profile;

  static Outlook? _cached;
  static Future<Outlook?> load() async {
    if (_cached != null) return _cached;
    try {
      _cached = Outlook(jsonDecode(await rootBundle.loadString('assets/outlook_model.json')) as Map<String, dynamic>);
    } catch (_) {
      _cached = null;
    }
    return _cached;
  }

  Map<String, dynamic> forMonth(int month, {int horizon = 3}) {
    var mid = 0.0;
    for (var k = 1; k <= horizon; k++) {
      mid += profile[(month - 1 + k) % 12 + 1]!;
    }
    final r = (m['range80'] as Map)['$horizon'] as List;
    double pct(double v) => ((math.exp(v) - 1) * 1000).round() / 10;
    return {
      'horizon_months': horizon,
      'expected_change_pct': pct(mid),
      'range80_pct': [pct(mid + (r[0] as num).toDouble()), pct(mid + (r[1] as num).toDouble())],
      'data_from': m['data_from'],
      'data_to': m['data_to'],
      'market': m['market'],
      'model_version': version,
    };
  }
}

/// Market data for the estimate, from app_market_inputs (FR-33): the latest administrator rate of the nearest
/// market, or else its last stored AMIS price.
class MarketInputs {
  MarketInputs(this.raw);
  final Map<String, dynamic> raw;
  Map<String, dynamic>? get market => raw['market'] == null ? null : Map<String, dynamic>.from(raw['market'] as Map);
  Map<String, dynamic>? get rate => raw['rate'] == null ? null : Map<String, dynamic>.from(raw['rate'] as Map);
  Map<String, dynamic>? get stored => raw['stored'] == null ? null : Map<String, dynamic>.from(raw['stored'] as Map);
  int get staleDays => (raw['stale_days'] as num?)?.toInt() ?? PriceRules.staleAfterDays;
  String get marketName => (market?['name'] as String?) ?? 'Okara';
}

class PriceEngine {
  static String modelVersion(Outlook? o) => PriceRules.version + (o == null ? '' : '+${o.version}');

  /// The estimate in the same form as price_estimates.result (PriceEstimate in models.dart).
  /// [probs] has the keys good / medium / moldy and sums to 1.
  static Map<String, dynamic> estimate(Map<String, double> probs, MarketInputs inputs, Outlook? outlook,
      {DateTime? today}) {
    final now = today ?? DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final outlookNow = outlook?.forMonth(now.month);
    num low, high;
    DateTime used;
    String source;
    final rate = inputs.rate, stored = inputs.stored;
    if (rate != null) {
      low = rate['rate_low'] as num;
      high = rate['rate_high'] as num;
      used = DateTime.parse(rate['rate_date'] as String);
      source = 'market_rate';
    } else if (stored != null) {
      low = high = (stored['price_per_40kg'] as num).round();
      used = DateTime.parse(stored['price_date'] as String);
      source = 'amis_stored';
    } else {
      return {'available': false, 'reason': 'NO_MARKET_DATA', 'outlook': outlookNow, 'model_version': modelVersion(outlook)};
    }

    final ranked = [...PriceRules.order]..sort((a, b) => (probs[b] ?? 0).compareTo(probs[a] ?? 0));
    final grade = ranked.first;
    final uncertain = (probs[grade] ?? 0) < PriceRules.confidenceThreshold;
    final shown = (uncertain ? ranked.take(2).toList() : [grade])
      ..sort((a, b) => PriceRules.order.indexOf(a).compareTo(PriceRules.order.indexOf(b)));
    final bands = shown.map((g) => PriceRules.band(g, low, high)).toList();
    final lows = bands.map((b) => b.$1).toList();
    final priceLow = lows.contains(null) ? null : lows.cast<int>().reduce(math.min);
    final priceHigh = bands.map((b) => b.$2).reduce(math.max);
    final age = day.difference(DateTime(used.year, used.month, used.day)).inDays;
    final isStale = age > inputs.staleDays || source == 'amis_stored';
    final q = PriceRules.qualityScore(probs);
    String iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final factors = <Map<String, dynamic>>[
      {'key': source == 'market_rate' ? 'market_rate' : 'amis_stored_price', 'market': inputs.marketName,
        'low': low, 'high': high, 'date': iso(used)},
      {'key': 'grade', 'grade': grade, 'confidence': ((probs[grade] ?? 0) * 1000).round() / 1000},
      if (shown.contains('medium')) {'key': 'medium_factor', 'factor': PriceRules.bLowFactor},
      if (shown.contains('moldy')) {'key': 'moldy_below', 'below': (PriceRules.bLowFactor * low).round()},
      if (uncertain) {'key': 'uncertain_two_grades', 'grades': shown, 'threshold': PriceRules.confidenceThreshold},
      if (isStale) {'key': 'older_data', 'days_old': age},
      {'key': 'quality_score', 'value': q},
    ];
    return {
      'available': true,
      'market': inputs.marketName,
      'grade': grade,
      'grades_in_range': shown,
      'uncertain': uncertain,
      'quality_score': q,
      'price_low': priceLow,
      'price_high': priceHigh,
      'unit': 'PKR per 40 kg',
      'is_stale': isStale,
      'data_source': source,
      'factors': factors,
      'note_keys': ['reference_only', if (shown.contains('good')) 'moisture', if (shown.contains('moldy')) 'moldy_dry_sell'],
      'outlook': outlookNow,
      'model_version': modelVersion(outlook),
      'rate_id': rate?['id'],
      'market_id': inputs.market?['id'],
    };
  }
}
