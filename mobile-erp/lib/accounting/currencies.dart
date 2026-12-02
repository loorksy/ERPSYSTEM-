/// The currencies offered for the books and the funds (1.1). The books
/// keep one base currency (kv `currency_code`); a fund may be kept in
/// another one (`acc_funds.currency`), valued in the base currency.
library;

class CurrencyInfo {
  const CurrencyInfo(this.code, this.name, this.symbol, [this.subunit]);
  final String code;
  final String name;
  final String symbol;

  /// The hundredth's name for «التفقيط»: (1, 2, 3–10, 11–99), e.g.
  /// (سنت، سنتان، سنتات، سنتًا).
  final (String, String, String, String)? subunit;
}

const _cent = ('سنت', 'سنتان', 'سنتات', 'سنتًا');
const _qirsh = ('قرش', 'قرشان', 'قروش', 'قرشًا');
const _fils = ('فلس', 'فلسان', 'فلوس', 'فلسًا');

const currencies = [
  CurrencyInfo('USD', 'دولار أمريكي', r'$', _cent),
  CurrencyInfo('TRY', 'ليرة تركية', '₺', _qirsh),
  CurrencyInfo('SYP', 'ليرة سورية', 'ل.س', _qirsh),
  CurrencyInfo('EUR', 'يورو', '€', _cent),
  CurrencyInfo('SAR', 'ريال سعودي', 'ر.س', ('هللة', 'هللتان', 'هللات', 'هللة')),
  CurrencyInfo('AED', 'درهم إماراتي', 'د.إ', _fils),
  CurrencyInfo('IQD', 'دينار عراقي', 'د.ع', _fils),
  CurrencyInfo('JOD', 'دينار أردني', 'د.أ', _fils),
  CurrencyInfo('EGP', 'جنيه مصري', 'ج.م', _qirsh),
  CurrencyInfo('LBP', 'ليرة لبنانية', 'ل.ل', _qirsh),
];

CurrencyInfo? currencyInfo(String code) {
  final c = code.trim().toUpperCase();
  for (final x in currencies) {
    if (x.code == c) return x;
  }
  return null;
}

/// «ليرة تركية (TRY)», or the code alone when unknown.
String currencyLabel(String code) {
  final c = currencyInfo(code);
  return c == null ? code : '${c.name} (${c.code})';
}

/// The short name: «ليرة تركية», or the code.
String currencyName(String code) => currencyInfo(code)?.name ?? code;

/// An exchange rate typed by the user («34.5», «٣٤٫٥», «13,000»): units of
/// a currency per one unit of the books' currency. Null when not a
/// positive number.
double? parseRate(String text) {
  const arabic = '٠١٢٣٤٥٦٧٨٩';
  const persian = '۰۱۲۳۴۵۶۷۸۹';
  final b = StringBuffer();
  for (final r in text.trim().runes) {
    final ch = String.fromCharCode(r);
    var i = arabic.indexOf(ch);
    if (i < 0) i = persian.indexOf(ch);
    if (i >= 0) {
      b.write(i);
    } else if (ch == '٫') {
      b.write('.');
    } else if (ch == ',' || ch == '٬' || ch == ' ') {
      continue;
    } else {
      b.write(ch);
    }
  }
  final v = double.tryParse(b.toString());
  return v == null || v <= 0 || v.isNaN || v.isInfinite ? null : v;
}

/// 34.0 → «34», 0.925 → «0.925», 13000 → «13,000».
String formatRate(double v) {
  var s = v.toStringAsFixed(v >= 100 ? 2 : 4);
  if (s.contains('.')) s = s.replaceAll(RegExp(r'\.?0+$'), '');
  final parts = s.split('.');
  final whole = parts.first.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return parts.length == 1 ? whole : '$whole.${parts[1]}';
}
