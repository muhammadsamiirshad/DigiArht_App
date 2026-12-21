import 'package:flutter/widgets.dart';

import 'strings_en.dart';
import 'strings_ur.dart';

/// Urdu / English text (FR-03, NFR-05).
/// All text lives in strings_en.dart and strings_ur.dart: add a key to BOTH files.
/// `{name}` in a string is replaced by the matching argument.
class L10n {
  const L10n(this.lang);
  final String lang;

  static const supported = [Locale('ur'), Locale('en')];

  String t(String key, [Map<String, Object?> args = const {}]) {
    var s = (lang == 'ur' ? ur[key] : en[key]) ?? en[key] ?? key;
    args.forEach((k, v) => s = s.replaceAll('{$k}', '${v ?? ''}'));
    return s;
  }
}

extension TrContext on BuildContext {
  String tr(String key, [Map<String, Object?> args = const {}]) =>
      L10n(Localizations.localeOf(this).languageCode).t(key, args);

  bool get isUrdu => Localizations.localeOf(this).languageCode == 'ur';
}
