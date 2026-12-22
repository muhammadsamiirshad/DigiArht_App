import 'package:digiarht/data/models.dart';
import 'package:digiarht/grading/grading_api.dart';
import 'package:digiarht/grading/price_engine.dart';
import 'package:digiarht/core/format.dart';
import 'package:digiarht/core/routing.dart';
import 'package:digiarht/core/validators.dart';
import 'package:digiarht/core/districts.dart';
import 'package:digiarht/features/kyc/kyc_screens.dart' show CnicFormatter;
import 'package:digiarht/features/profile/notification_settings_screen.dart' show notificationGroup;
import 'package:digiarht/l10n/l10n.dart';
import 'package:digiarht/l10n/strings_en.dart';
import 'package:digiarht/l10n/strings_ur.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Pakistani mobile numbers are normalised to +92', () {
    expect(normalisePkPhone('0300 1234567'), '+923001234567');
    expect(normalisePkPhone('3001234567'), '+923001234567');
    expect(normalisePkPhone('+92 300 1234567'), '+923001234567');
    expect(normalisePkPhone('0092-300-1234567'), '+923001234567');
    expect(normalisePkPhone('042 1234567'), isNull);
    expect(normalisePkPhone('0300 123'), isNull);
  });

  test('Urdu and English have the same keys', () {
    expect(ur.keys.toSet(), en.keys.toSet());
  });

  test('placeholders are filled', () {
    expect(const L10n('en').t('photo_n_of_m', {'n': 2, 'm': 3}), 'Photo 2 of 3');
    expect(const L10n('ur').t('photo_n_of_m', {'n': 2, 'm': 3}), 'تصویر 2 از 3');
    expect(const L10n('en').t('no_such_key'), 'no_such_key');
  });

  test('grades are words, with the letter for the price rules', () {
    expect(const L10n('en').t('grade_good'), 'Good (A)');
    expect(const L10n('en').t('grade_moldy'), 'Moldy (C)');
  });

  test('agent can bid only when verified and not penalised (FR-17, FR-27)', () {
    final ok = AgentStatus.fromMap({'verified': true, 'rating': 4.5, 'completed_deals': 3, 'failed_deals': 0});
    expect(ok.canBid, isTrue);
    final penalised = AgentStatus.fromMap({
      'verified': true,
      'penalised_until': DateTime.now().add(const Duration(days: 3)).toUtc().toIso8601String(),
    });
    expect(penalised.isPenalised, isTrue);
    expect(penalised.canBid, isFalse);
    final pending = AgentStatus.fromMap({'verified': false, 'submission': {'status': 'pending'}});
    expect(pending.canBid, isFalse);
    expect(pending.submissionStatus, 'pending');
  });

  // ---------------------------------------------------------------- price engine = the API's price-engine-v1
  // Expected values computed with the Python price rules (price_rules.py) on the same inputs (2026-12-16).
  final outlook = Outlook({
    'version': 'outlook-v1', 'market': 'Okara', 'data_from': '2018-01-01', 'data_to': '2026-07-01',
    'monthly_mean_log_change': {'1': -0.0271, '2': 0.02948, '3': 0.0527, '4': 0.03034, '5': -0.03816, '6': -0.11465,
      '7': 0.01954, '8': -0.02602, '9': 0.0764, '10': 0.04558, '11': 0.06522, '12': -0.00461},
    'range80': {'1': [-0.13856, 0.11258], '3': [-0.174, 0.14802]},
  });
  final rate = MarketInputs({'market': {'id': 'm1', 'name': 'Okara'},
    'rate': {'id': 'r1', 'rate_low': 2300, 'rate_high': 2600, 'rate_date': '2026-12-15'}, 'stored': null, 'stale_days': 2});
  final today = DateTime(2026, 12, 16);

  test('price rules match the API price engine', () {
    final cases = <List<Object?>>[
      [{'good': .90, 'medium': .08, 'moldy': .02}, 'good', 9.5, 2300, 2600, false],
      [{'good': .10, 'medium': .85, 'moldy': .05}, 'medium', 6.7, 1794, 2299, false],
      [{'good': .02, 'medium': .10, 'moldy': .88}, 'moldy', 0.9, null, 1793, false],
      [{'good': .50, 'medium': .45, 'moldy': .05}, 'good', 8.0, 1794, 2600, true],
      [{'good': .05, 'medium': .45, 'moldy': .50}, 'moldy', 3.5, null, 2299, true],
    ];
    for (final c in cases) {
      final e = PriceEngine.estimate((c[0] as Map).cast<String, double>(), rate, outlook, today: today);
      expect([e['grade'], e['quality_score'], e['price_low'], e['price_high'], e['uncertain']], c.sublist(1), reason: '$c');
      expect(e['is_stale'], false);
      expect((e['outlook'] as Map)['expected_change_pct'], 5.7);
      expect((e['outlook'] as Map)['range80_pct'], [-11.2, 22.5]);
    }
  });

  test('FR-33: stored AMIS price when there is no rate, always marked older data', () {
    final e = PriceEngine.estimate({'good': .9, 'medium': .08, 'moldy': .02},
        MarketInputs({'market': {'id': 'm1', 'name': 'Okara'}, 'rate': null,
          'stored': {'price_per_40kg': 2406.8, 'price_date': '2026-07-01'}, 'stale_days': 2}), outlook, today: today);
    expect([e['price_low'], e['price_high'], e['is_stale'], e['data_source']], [2407, 2407, true, 'amis_stored']);
    final none = PriceEngine.estimate({'good': 1, 'medium': 0, 'moldy': 0},
        MarketInputs({'market': null, 'rate': null, 'stored': null}), outlook, today: today);
    expect(none['available'], false);
  });

  test('a rate older than 2 days is marked', () {
    final old = MarketInputs({'market': {'id': 'm1', 'name': 'Okara'},
      'rate': {'id': 'r1', 'rate_low': 2300, 'rate_high': 2600, 'rate_date': '2026-12-10'}, 'stale_days': 2});
    final e = PriceEngine.estimate({'good': .9, 'medium': .08, 'moldy': .02}, old, outlook, today: today);
    expect(e['is_stale'], true);
    expect((e['factors'] as List).any((f) => f['key'] == 'older_data' && f['days_old'] == 6), true);
  });

  // ---------------------------------------------------------------- the grading API's reply (digiarht-api-1)
  // The documented example reply (docs/MODEL_ENDPOINT.md).
  final apiReply = {
    'ok': true,
    'grade': 'good',
    'grade_letter': 'A',
    'confidence': 0.9961,
    'uncertain': false,
    'mold_warning': false,
    'probs': {'good': 0.9961, 'medium': 0.0039, 'moldy': 0.0},
    'quality_score': 10.0,
    'price': {
      'grades_in_range': ['A'],
      'price_today': {'low': 2300, 'high': 2600, 'text': 'Rs 2,300 - 2,600 per 40 kg'},
      'rate_used': {'low': 2300.0, 'high': 2600.0, 'date': '2026-12-22', 'is_stale': false},
      'outlook_3_months': {
        'expected_change_pct': 5.7,
        'range80_pct': [-11.2, 22.5],
        'price_range_in_3_months': {'low': 2042, 'high': 3185},
        'note': 'Seasonal outlook based on past years at Okara (AMIS monthly data). Not a guaranteed future price.',
      },
    },
    'notes': [
      'Reference estimate only. Not a certified grade or a guaranteed price.',
      'Price within the Good range depends mainly on moisture, which a photo cannot measure.',
    ],
    'grading_details': {'path': 'fast'},
    'api_version': 'digiarht-api-1',
  };

  test('grading API reply is read field by field', () {
    final p = PhotoGrade.fromApi(apiReply);
    expect([p.grade, p.qualityScore, p.uncertain, p.moldWarning, p.version], ['good', 10.0, false, false, 'digiarht-api-1']);
    expect(p.probs['good'], closeTo(0.9961, 1e-9));
    expect(p.notes.length, 2);
    expect([p.price?['low'], p.price?['high']], [2300, 2600]);
    expect(p.outlook?['expected_change_pct'], 5.7);
    final moldy = PhotoGrade.fromApi({...apiReply, 'grade': 'moldy', 'mold_warning': true, 'uncertain': true,
      'probs': {'good': 0, 'medium': 0.3, 'moldy': 0.7}, 'price': null});
    expect([moldy.grade, moldy.moldWarning, moldy.uncertain, moldy.price], ['moldy', true, true, null]);
    expect(() => PhotoGrade.fromApi({'ok': true}), throwsA(isA<Exception>()));
  });

  test('FR-32: photos are combined by averaging their probabilities', () {
    final g = CombinedGrade([
      PhotoGrade(probs: {'good': .9, 'medium': .1, 'moldy': 0}, grade: 'good', notes: ['a', 'b']),
      PhotoGrade(probs: {'good': .3, 'medium': .6, 'moldy': .1}, grade: 'medium', notes: ['a']),
      PhotoGrade(probs: {'good': .6, 'medium': .3, 'moldy': .1}, grade: 'good', version: 'digiarht-api-1'),
    ]);
    expect(g.grade, 'good');
    expect(g.probs['good'], closeTo(0.6, 1e-9));
    expect(g.qualityScore, 8.2);                                    // 10 x (0.6 + 0.67 x 0.3333) = 8.23
    expect(g.flags['photos_disagree'], true);
    expect(g.flags['low_confidence'], false);
    expect(g.notes, ['a', 'b']);                                    // every note once, in order
    expect(g.modelVersion, 'digiarht-api-1');
    final unsure = CombinedGrade([PhotoGrade(probs: {'good': 1, 'medium': 0, 'moldy': 0}, grade: 'good', uncertain: true)]);
    expect(unsure.flags['low_confidence'], true);                   // any uncertain photo makes the grade uncertain
  });

  test('the app price rules give the API example (2300-2600, +5.7 %)', () {
    final p = PhotoGrade.fromApi(apiReply);
    final e = PriceEngine.estimate(p.probs, rate, outlook, today: today);
    expect([e['price_low'], e['price_high']], [p.price?['low'], p.price?['high']]);
  });

  // ---------------------------------------------------------------- v3 screens
  test('freight: trips, per 40 kg, break-even bid and margin (screen 16, FR-20)', () {
    final f = Freight(distanceKm: 30, ratePerKm: 120, truckCapacityKg: 10000, quantityKg: 4800, labour: 2000,
        resalePer40kg: 3000);
    expect(f.trips, 1);
    expect(f.total, 30 * 120 + 2000);                 // 5,600
    expect(f.per40kg, closeTo(5600 / 120, 1e-9));      // 120 bags of 40 kg -> 46.67
    expect(f.breakEvenBid, closeTo(3000 - 5600 / 120, 1e-9));
    expect(f.marginFor(2900), closeTo((3000 - 2900 - 5600 / 120) * 120, 1e-6));
    final big = Freight(distanceKm: 10, ratePerKm: 100, truckCapacityKg: 5000, quantityKg: 12000, labour: 0, returnTrip: true);
    expect(big.trips, 3);
    expect(big.total, 3 * 20 * 100);
    expect(big.breakEvenBid, isNull);
  });

  test('straight-line estimate is 1.3 x the distance, marked approximate', () {
    final d = RoadDistance.estimate(30.8138, 73.4534, 30.90, 73.50);
    expect(d.approximate, isTrue);
    expect(d.km, closeTo(RoadDistance.haversineKm(30.8138, 73.4534, 30.90, 73.50) * 1.3, 0.06));
  });

  test('mun and kg', () {
    expect(munToKg(120), 4800);
    expect(munText(4800), '120 mun');
    expect(munText(1000), '25 mun');
    expect(munText(1020), '25.5 mun');
  });

  test('app versions compare by number (screen 48)', () {
    expect(compareVersions('1.2.10', '1.2.9'), greaterThan(0));
    expect(compareVersions('1.1.0+3', '1.1.0'), 0);
    expect(compareVersions('1.0.0', '1.2.0'), lessThan(0));
  });

  test('phone digits for call and WhatsApp links', () {
    expect(pkPhoneDigits('923001234567'), '923001234567');
    expect(pkPhoneDigits('+92 300 1234567'), '923001234567');
    expect(pkPhoneDigits('03001234567'), '923001234567');
    expect(phoneDisplay('923001234567'), '+92 300 1234567');
    expect(pkPhoneDigits(null), isNull);
  });

  test('CNIC format and notification groups', () {
    expect(validCnic('35202-1234567-1'), isTrue);
    expect(validCnic('3520212345671'), isFalse);
    expect(CnicFormatter().formatEditUpdate(TextEditingValue.empty, const TextEditingValue(text: '3520212345671')).text,
        '35202-1234567-1');
    expect(notificationGroup('new_bid'), 'new_bid');
    expect(notificationGroup('deal_expired'), 'deals');
    expect(notificationGroup('verification_rejected'), 'account');
  });

  test('every text is translated into Urdu', () {
    for (final k in ['tagline', 'freight_calculator', 'kyc_title', 'faq_window_a', 'ns_deals_title', 'pick_district']) {
      expect(ur[k], isNotNull, reason: k);
      expect(ur[k], isNot(en[k]), reason: k);
    }
  });

  // ---------------------------------------------------------------- districts and form checks
  test('district list: complete, no duplicates, Okara present', () {
    expect(Districts.all.length, 172);
    expect(Districts.all.map((d) => d.name).toSet().length, Districts.all.length);
    expect(Districts.all.every((d) => d.urdu.isNotEmpty && Districts.provinceUrdu.containsKey(d.province)), isTrue);
    expect(Districts.byName('okara')?.name, 'Okara');                 // any case
    expect(Districts.byName('  Dera  Ghazi Khan ')?.name, 'Dera Ghazi Khan');
    expect(Districts.isValid('fghbsj'), isFalse);
    expect(Districts.isValid(null), isFalse);
  });

  test('district search: as you type, starting letters first', () {
    final o = Districts.search('o').map((d) => d.name).toList();
    expect(o.first, 'Okara');
    expect(o, everyElement(anyOf(startsWith('O'), contains(' O'))));   // one letter: names starting with it only
    expect(Districts.search('ok').map((d) => d.name), ['Okara']);
    expect(Districts.search('اوکا').single.name, 'Okara');             // Urdu
    expect(Districts.search('nawabshah').single.name, 'Shaheed Benazirabad');   // older name
    expect(Districts.search('dg khan').first.name, 'Dera Ghazi Khan');
    expect(Districts.search('xyzq'), isEmpty);
    expect(Districts.search('').length, 172);
  });

  test('names, places and numbers are checked', () {
    expect(Validators.personName('  Muhammad   Ali '), 'Muhammad Ali');
    expect(Validators.personName('محمد علی'), 'محمد علی');
    expect(Validators.personName('a'), isNull);
    expect(Validators.personName('Ali123'), isNull);
    expect(Validators.personName('---'), isNull);
    expect(Validators.placeName('Al-Madina Traders & Co.'), 'Al-Madina Traders & Co.');
    expect(Validators.placeName('12345'), isNull);
    expect(Validators.optionalPlace(''), '');
    expect(Validators.optionalPlace('Near Chak 5/4-L'), 'Near Chak 5/4-L');
    expect(Validators.optionalPlace('!!!'), isNull);
    expect(Validators.reason('no show'), 'no show');
    expect(Validators.reason('..'), isNull);
    expect(Validators.wholeNumber('2500', min: 100, max: 100000), 2500);
    expect(Validators.wholeNumber('50', min: 100, max: 100000), isNull);
    expect(Validators.decimal('120.5', min: 1, max: 25000, decimals: 1), 120.5);
    expect(Validators.decimal('1.2.3', min: 1, max: 25000), isNull);
    expect(Validators.decimal('0', min: 1, max: 25000), isNull);
    expect(validEmail('sami.test@gmail.com'), isTrue);
    expect(validEmail('sami@a'), isFalse);
  });
}
