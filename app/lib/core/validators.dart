import 'package:flutter/services.dart';

/// Checks for what people type, used by every form in the app. Each returns the cleaned value
/// (extra spaces removed) or null when the input is not acceptable, so a screen can write
///   final name = Validators.personName(_name.text);
///   if (name == null) return showInfo(context, context.tr('name_invalid'));
class Validators {
  Validators._();

  static final _spaces = RegExp(r'\s+');
  static final _letter = RegExp(r'\p{L}', unicode: true);
  static final _digit = RegExp(r'\d');

  /// Letters of any script (English or Urdu), spaces and . ' - only.
  static final _nameChars = RegExp(r"^[\p{L}\p{M} .'\-]+$", unicode: true);

  /// Letters, digits, spaces and common punctuation for a shop or place.
  static final _placeChars = RegExp(r"^[\p{L}\p{M}\p{N} .,'&()/#\-]+$", unicode: true);

  /// For a name field: digits and symbols cannot even be typed.
  static final nameInput = <TextInputFormatter>[
    FilteringTextInputFormatter.deny(RegExp(r'[0-9@#$%^&*_=+<>{}\[\]|\\/~`"!?;:]')),
    LengthLimitingTextInputFormatter(60),
  ];

  /// Trims and collapses runs of spaces.
  static String clean(String s) => s.trim().replaceAll(_spaces, ' ');

  static int _letters(String s) => _letter.allMatches(s).length;

  /// A person's name: 2-60 characters, at least 2 letters, no digits or symbols.
  static String? personName(String input) {
    final v = clean(input);
    if (v.length < 2 || v.length > 60 || !_nameChars.hasMatch(v) || _letters(v) < 2) return null;
    return v;
  }

  /// A business, market or place name: 2-[max] characters with at least 2 letters.
  static String? placeName(String input, {int max = 100}) {
    final v = clean(input);
    if (v.length < 2 || v.length > max || !_placeChars.hasMatch(v) || _letters(v) < 2) return null;
    return v;
  }

  /// An optional landmark: empty is fine (returns ''), otherwise a place name of at most [max] characters.
  static String? optionalPlace(String input, {int max = 80}) {
    final v = clean(input);
    if (v.isEmpty) return '';
    return placeName(v, max: max);
  }

  /// Free text such as a report reason: at least [minLetters] letters, at most [max] characters.
  static String? reason(String input, {int minLetters = 3, int max = 300}) {
    final v = clean(input);
    if (v.length > max || _letters(v) < minLetters) return null;
    return v;
  }

  /// A whole number in [min, max] (prices in rupees, days, ...).
  static int? wholeNumber(String input, {required int min, required int max}) {
    final v = int.tryParse(input.trim());
    if (v == null || v < min || v > max) return null;
    return v;
  }

  /// A decimal number in [min, max] with at most [decimals] digits after the point.
  static double? decimal(String input, {required double min, required double max, int decimals = 2}) {
    final t = input.trim();
    if (!RegExp('^\\d+(\\.\\d{1,$decimals})?\$').hasMatch(t)) return null;
    final v = double.tryParse(t);
    if (v == null || v < min || v > max) return null;
    return v;
  }

  /// True when the text has a digit (used to reject phone numbers typed into name fields).
  static bool hasDigit(String s) => _digit.hasMatch(s);
}

/// A Pakistani mobile number in any usual form (0300 1234567, 3001234567, +92 300 1234567, 0092-...)
/// as +923001234567, or null when it is not a mobile number.
String? normalisePkPhone(String input) {
  final d = input.replaceAll(RegExp(r'[^0-9+]'), '');
  final m = RegExp(r'^(?:\+92|0092|92|0)?(3\d{9})$').firstMatch(d);
  return m == null ? null : '+92${m.group(1)}';
}

/// An email address with a name, an @ and a domain ending in at least two letters.
bool validEmail(String v) => RegExp(r'^[^@\s]+@[^@\s]+\.[A-Za-z]{2,}$').hasMatch(v.trim());

/// A CNIC number in the form 35202-1234567-1.
bool validCnic(String v) => RegExp(r'^\d{5}-\d{7}-\d$').hasMatch(v);
