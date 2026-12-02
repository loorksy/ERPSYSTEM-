import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../accounting/money.dart';
import 'report_doc.dart';

/// How a line of the Excel sheet looks.
enum ExcelLineStyle { plain, title, bold, head }

/// One line of a report's Excel sheet: what [excelReport] writes and what
/// the preview shows.
class ExcelLine {
  const ExcelLine(
    this.cells, {
    this.style = ExcelLineStyle.plain,
    this.numbers = false,
  });
  final List<String> cells;
  final ExcelLineStyle style;

  /// Cells after the first that hold an amount are written as numbers.
  final bool numbers;

  /// Whether cell [i] is written as a number.
  bool isNumber(int i) => numbers && i > 0 && numberOf(cells[i]) != null;
}

/// The lines of a report's sheet: the title, the summary, then each table
/// with its header and total.
List<ExcelLine> excelLines(ReportDoc doc) {
  final out = <ExcelLine>[
    ExcelLine([doc.title], style: ExcelLineStyle.title),
    ExcelLine([doc.subtitle]),
  ];
  if (doc.summary.isNotEmpty) {
    out.add(const ExcelLine([]));
    for (final (label, value) in doc.summary) {
      out.add(ExcelLine([label, value], numbers: true));
    }
  }
  if (doc.words != null) out.add(ExcelLine([doc.words!]));
  for (final t in doc.tables) {
    out.add(const ExcelLine([]));
    if (t.title != null) {
      out.add(ExcelLine([t.title!], style: ExcelLineStyle.bold));
    }
    out.add(ExcelLine(t.headers, style: ExcelLineStyle.head));
    for (final r in t.rows) {
      out.add(ExcelLine(r, numbers: true));
    }
    if (t.total != null) {
      out.add(ExcelLine(t.total!, style: ExcelLineStyle.bold, numbers: true));
    }
  }
  if (doc.note != null) {
    out.add(const ExcelLine([]));
    out.add(ExcelLine([doc.note!]));
  }
  return out;
}

/// «1,250.50» → 1250.5; null for anything that is not an amount.
double? numberOf(String s) {
  final t = s.trim().replaceAll('−', '-');
  if (!RegExp(r'^-?[\d,]+(\.\d+)?$').hasMatch(t)) return null;
  final c = parseCents(t);
  return c == null ? null : c / centsPerUnit;
}

/// A report as an Excel workbook (one right-to-left sheet). Amounts are
/// written as numbers so they can be summed in Excel.
Uint8List excelReport(ReportDoc doc) {
  final book = Excel.createExcel();
  final initial = book.getDefaultSheet()!;
  final name = _sheetName(doc.title, initial);
  final sheet = book[name];
  sheet.isRTL = true;
  final styles = {
    ExcelLineStyle.title: CellStyle(bold: true, fontSize: 14),
    ExcelLineStyle.bold: CellStyle(bold: true),
    ExcelLineStyle.head: CellStyle(
      bold: true,
      backgroundColorHex: ExcelColor.fromHexString('#F1F4F2'),
    ),
  };
  var widest = 2;
  for (final line in excelLines(doc)) {
    final r = sheet.maxRows;
    final cells = line.cells;
    if (cells.length > widest) widest = cells.length;
    sheet.appendRow([
      for (var i = 0; i < cells.length; i++)
        line.isNumber(i)
            ? DoubleCellValue(numberOf(cells[i])!)
            : TextCellValue(cells[i]),
    ]);
    final style = styles[line.style];
    if (style != null) {
      for (var i = 0; i < cells.length; i++) {
        sheet
            .cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: r))
            .cellStyle = style;
      }
    }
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

String _sheetName(String raw, String avoid) {
  var n = raw.replaceAll(RegExp(r"[\[\]:*?/\\'\x00-\x1f]"), '_').trim();
  if (n.isEmpty) n = 'التقرير';
  n = String.fromCharCodes(n.runes.take(31));
  return n.toLowerCase() == avoid.toLowerCase() ? 'التقرير' : n;
}
