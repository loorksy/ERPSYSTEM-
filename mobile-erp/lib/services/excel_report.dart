import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../accounting/money.dart';
import 'report_doc.dart';

/// A report as an Excel workbook (one right-to-left sheet): the title,
/// the summary, then each table with its header and total. Amounts are
/// written as numbers so they can be summed in Excel.
Uint8List excelReport(ReportDoc doc) {
  final book = Excel.createExcel();
  final initial = book.getDefaultSheet()!;
  final name = _sheetName(doc.title, initial);
  final sheet = book[name];
  sheet.isRTL = true;
  final bold = CellStyle(bold: true);
  final head = CellStyle(
    bold: true,
    backgroundColorHex: ExcelColor.fromHexString('#F1F4F2'),
  );
  void row(List<String> cells, {CellStyle? style, bool numbers = false}) {
    final r = sheet.maxRows;
    sheet.appendRow([
      for (var i = 0; i < cells.length; i++)
        numbers && i > 0 ? _value(cells[i]) : TextCellValue(cells[i]),
    ]);
    if (style != null) {
      for (var i = 0; i < cells.length; i++) {
        sheet
            .cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: r))
            .cellStyle = style;
      }
    }
  }

  row([doc.title], style: CellStyle(bold: true, fontSize: 14));
  row([doc.subtitle]);
  if (doc.summary.isNotEmpty) {
    row(const []);
    for (final (label, value) in doc.summary) {
      row([label, value], numbers: true);
    }
  }
  if (doc.words != null) row([doc.words!]);
  var widest = 2;
  for (final t in doc.tables) {
    row(const []);
    if (t.title != null) row([t.title!], style: bold);
    row(t.headers, style: head);
    if (t.headers.length > widest) widest = t.headers.length;
    for (final r in t.rows) {
      row(r, numbers: true);
    }
    if (t.total != null) row(t.total!, style: bold, numbers: true);
  }
  if (doc.note != null) {
    row(const []);
    row([doc.note!]);
  }
  sheet.setColumnWidth(0, 34);
  for (var i = 1; i < widest; i++) {
    sheet.setColumnWidth(i, 16);
  }
  book.setDefaultSheet(name);
  book.delete(initial);
  final bytes = book.encode();
  if (bytes == null) throw StateError('تعذر إنشاء ملف Excel.');
  return Uint8List.fromList(bytes);
}

/// «1,250.50» → 1250.5 (a number cell); anything else stays text.
CellValue _value(String s) {
  final t = s.trim().replaceAll('−', '-');
  if (RegExp(r'^-?[\d,]+(\.\d+)?$').hasMatch(t)) {
    final c = parseCents(t);
    if (c != null) return DoubleCellValue(c / centsPerUnit);
  }
  return TextCellValue(s);
}

String _sheetName(String raw, String avoid) {
  var n = raw.replaceAll(RegExp(r"[\[\]:*?/\\'\x00-\x1f]"), '_').trim();
  if (n.isEmpty) n = 'التقرير';
  n = String.fromCharCodes(n.runes.take(31));
  return n.toLowerCase() == avoid.toLowerCase() ? 'التقرير' : n;
}
