/// «التفقيط»: an amount in Arabic words, for vouchers (1.1).
library;

const _ones = [
  '',
  'واحد',
  'اثنان',
  'ثلاثة',
  'أربعة',
  'خمسة',
  'ستة',
  'سبعة',
  'ثمانية',
  'تسعة',
];
const _teens = [
  'عشرة',
  'أحد عشر',
  'اثنا عشر',
  'ثلاثة عشر',
  'أربعة عشر',
  'خمسة عشر',
  'ستة عشر',
  'سبعة عشر',
  'ثمانية عشر',
  'تسعة عشر',
];
const _tens = [
  '',
  '',
  'عشرون',
  'ثلاثون',
  'أربعون',
  'خمسون',
  'ستون',
  'سبعون',
  'ثمانون',
  'تسعون',
];
const _hundreds = [
  '',
  'مئة',
  'مئتان',
  'ثلاثمئة',
  'أربعمئة',
  'خمسمئة',
  'ستمئة',
  'سبعمئة',
  'ثمانمئة',
  'تسعمئة',
];

/// (one, two, 3–10, 11+) of a scale.
const _scales = [
  ('ألف', 'ألفان', 'آلاف', 'ألف'),
  ('مليون', 'مليونان', 'ملايين', 'مليون'),
  ('مليار', 'ملياران', 'مليارات', 'مليار'),
];

String _below100(int n) {
  if (n < 10) return _ones[n];
  if (n < 20) return _teens[n - 10];
  final t = n ~/ 10, u = n % 10;
  return u == 0 ? _tens[t] : '${_ones[u]} و${_tens[t]}';
}

String _below1000(int n) {
  final h = n ~/ 100, r = n % 100;
  if (h == 0) return _below100(r);
  if (r == 0) return _hundreds[h];
  return '${_hundreds[h]} و${_below100(r)}';
}

/// 1250 → «ألف ومئتان وخمسون»; 0 → «صفر».
String arabicNumberWords(int n) {
  if (n == 0) return 'صفر';
  if (n < 0) return 'سالب ${arabicNumberWords(-n)}';
  final parts = <String>[];
  var rest = n;
  final groups = <int>[];
  while (rest > 0) {
    groups.add(rest % 1000);
    rest ~/= 1000;
  }
  for (var i = groups.length - 1; i >= 0; i--) {
    final g = groups[i];
    if (g == 0) continue;
    if (i == 0) {
      parts.add(_below1000(g));
      continue;
    }
    final (one, two, few, many) = _scales[(i - 1).clamp(0, 2)];
    parts.add(switch (g) {
      1 => one,
      2 => two,
      >= 3 && <= 10 => '${_below1000(g)} $few',
      _ => '${_below1000(g)} $many',
    });
  }
  return parts.join(' و');
}

/// «فقط ألف ومئتان وخمسون دولار أمريكي وخمسون سنتًا لا غير». Without a
/// [subunit] the hundredths are written «و50/100».
String amountInWords(
  int cents, {
  String currency = '',
  (String, String, String, String)? subunit,
}) {
  final whole = cents.abs() ~/ 100;
  final frac = cents.abs() % 100;
  final cur = currency.trim().isEmpty ? '' : ' ${currency.trim()}';
  final String f;
  if (frac == 0) {
    f = '';
  } else if (subunit == null) {
    f = ' و${frac.toString().padLeft(2, '0')}/100';
  } else {
    final (one, two, few, many) = subunit;
    f = switch (frac) {
      1 => ' و$one واحد',
      2 => ' و$two',
      <= 10 => ' و${arabicNumberWords(frac)} $few',
      _ => ' و${arabicNumberWords(frac)} $many',
    };
  }
  return 'فقط ${arabicNumberWords(whole)}$cur$f لا غير';
}
