import 'package:intl/intl.dart';

final _num = NumberFormat.decimalPattern('en_US');

String rs(num? v) => v == null ? '-' : 'Rs ${_num.format(v)}';
String number(num? v) => v == null ? '-' : _num.format(v);

/// Quantities are stored in kilograms (design document, Section 5); a mun (maund) is 40 kg in the market.
const kgPerMun = 40.0;
double kgToMun(num kg) => kg / kgPerMun;
double munToKg(num mun) => mun * kgPerMun;

String kgText(num kg) => '${_num.format(kg)} kg';
String munText(num kg) {
  final m = kgToMun(kg);
  return '${m == m.roundToDouble() ? _num.format(m.round()) : m.toStringAsFixed(1)} mun';
}

/// "120 mun (4,800 kg)"
String qtyText(num kg) => '${munText(kg)} (${kgText(kg)})';

String dateTimeText(DateTime d) => DateFormat('d MMM yyyy, h:mm a').format(d.toLocal());
String dateText(DateTime d) => DateFormat('d MMM yyyy').format(d.toLocal());
String shortDate(DateTime d) => DateFormat('d MMM').format(d.toLocal());
String timeText(DateTime d) => DateFormat('h:mm a').format(d.toLocal());

String durationText(Duration d) {
  if (d.isNegative) return '0:00';
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  return '$h:$m';
}

/// "11:14:27" for countdowns
String clockText(Duration d) {
  if (d.isNegative) d = Duration.zero;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.inHours)}:${two(d.inMinutes.remainder(60))}:${two(d.inSeconds.remainder(60))}';
}

/// "5 min ago", "3 h ago", "2 d ago"
String agoText(DateTime d, {String now = 'now'}) {
  final s = DateTime.now().difference(d);
  if (s.inMinutes < 1) return now;
  if (s.inHours < 1) return '${s.inMinutes} min';
  if (s.inDays < 1) return '${s.inHours} h';
  return '${s.inDays} d';
}

/// Digits for wa.me links and tel: from "+923001234567", "923001234567" or "03001234567".
String? pkPhoneDigits(String? phone) {
  if (phone == null) return null;
  final d = phone.replaceAll(RegExp(r'[^0-9]'), '');
  if (RegExp(r'^923\d{9}$').hasMatch(d)) return d;
  if (RegExp(r'^03\d{9}$').hasMatch(d)) return '92${d.substring(1)}';
  if (RegExp(r'^3\d{9}$').hasMatch(d)) return '92$d';
  return d.isEmpty ? null : d;
}

String phoneDisplay(String? phone) {
  final d = pkPhoneDigits(phone);
  if (d == null) return '-';
  if (d.length == 12 && d.startsWith('92')) return '+92 ${d.substring(2, 5)} ${d.substring(5)}';
  return '+$d';
}

/// Compare "1.2.10" with "1.2.9": negative if a < b.
int compareVersions(String a, String b) {
  List<int> p(String v) => v.split('+').first.split('.').map((x) => int.tryParse(x) ?? 0).toList();
  final x = p(a), y = p(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}
