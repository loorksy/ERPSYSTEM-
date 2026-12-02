// Flutter 3.50 deprecates its bundled Material exports; keep the SDK widgets.
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lork_erp/services/excel_report.dart';
import 'package:lork_erp/services/pdf_reports.dart';
import 'package:lork_erp/ui/books/report_preview.dart';
import 'package:pdf/widgets.dart' as pw;

const _doc = ReportDoc(
  title: 'الصناديق',
  subtitle: 'الشركة · 2 كانون الأول 2026',
  summary: [('إجمالي النقدية', '1,250.50')],
  tables: [
    PdfTable(
      title: 'الأرصدة',
      headers: ['الصندوق', 'العملة', 'الرصيد'],
      rows: [
        ['الصندوق الرئيسي', 'USD', '1,000.50'],
        ['بنك', 'USD', '250.00'],
      ],
      total: ['المجموع', '', '1,250.50'],
    ),
  ],
  note: 'ملاحظة',
);

void main() {
  test('the Excel lines: title, summary, table and total', () {
    final lines = excelLines(_doc);
    expect(lines.first.cells, ['الصناديق']);
    expect(lines.first.style, ExcelLineStyle.title);
    final head = lines.firstWhere((l) => l.style == ExcelLineStyle.head);
    expect(head.cells, ['الصندوق', 'العملة', 'الرصيد']);
    final main = lines.firstWhere(
      (l) => l.cells.isNotEmpty && l.cells.first == 'الصندوق الرئيسي',
    );
    expect(main.isNumber(1), isFalse);
    expect(main.isNumber(2), isTrue);
    expect(numberOf('1,000.50'), 1000.5);
    expect(numberOf('−25.00'), -25);
    expect(numberOf('USD'), isNull);
    expect(lines.last.cells, ['ملاحظة']);
  });

  test('PDF text direction follows the text (Arabic never left to right)', () {
    expect(textDirectionOf('سند قبض'), pw.TextDirection.rtl);
    expect(textDirectionOf('2 كانون الأول 2026'), pw.TextDirection.rtl);
    expect(textDirectionOf('تركيا / غازي عنتاب'), pw.TextDirection.rtl);
    expect(textDirectionOf('1,250.50'), pw.TextDirection.ltr);
    expect(textDirectionOf('−25.00'), pw.TextDirection.ltr);
    expect(textDirectionOf('USD'), pw.TextDirection.ltr);
    expect(textDirectionOf('TR-01'), pw.TextDirection.ltr);
  });

  testWidgets('the Excel preview shows the sheet as a grid', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: ExcelPreview(lines: excelLines(_doc))),
        ),
      ),
    );
    expect(find.text('A'), findsOneWidget);
    expect(find.text('C'), findsOneWidget);
    expect(find.text('الصناديق'), findsOneWidget);
    expect(find.text('الصندوق الرئيسي'), findsOneWidget);
    expect(find.text('1,250.50'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}
