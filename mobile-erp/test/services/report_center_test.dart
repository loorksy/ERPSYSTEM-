import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lork_erp/accounting/books.dart';
import 'package:lork_erp/accounting/chart.dart';
import 'package:lork_erp/accounting/currencies.dart';
import 'package:lork_erp/accounting/cycle_posting.dart';
import 'package:lork_erp/accounting/deferred.dart';
import 'package:lork_erp/accounting/ledger.dart';
import 'package:lork_erp/accounting/parties.dart';
import 'package:lork_erp/accounting/reports.dart';
import 'package:lork_erp/accounting/tafqeet.dart';
import 'package:lork_erp/accounting/trading.dart';
import 'package:lork_erp/data/app_database.dart';
import 'package:lork_erp/services/excel_report.dart';
import 'package:lork_erp/services/pdf_reports.dart';
import 'package:lork_erp/services/report_center.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  test('amounts in Arabic words', () {
    expect(arabicNumberWords(0), 'صفر');
    expect(arabicNumberWords(7), 'سبعة');
    expect(arabicNumberWords(15), 'خمسة عشر');
    expect(arabicNumberWords(21), 'واحد وعشرون');
    expect(arabicNumberWords(100), 'مئة');
    expect(arabicNumberWords(250), 'مئتان وخمسون');
    expect(arabicNumberWords(1250), 'ألف ومئتان وخمسون');
    expect(arabicNumberWords(2000), 'ألفان');
    expect(arabicNumberWords(3500), 'ثلاثة آلاف وخمسمئة');
    expect(arabicNumberWords(11000), 'أحد عشر ألف');
    expect(arabicNumberWords(1000000), 'مليون');
    expect(arabicNumberWords(2300000), 'مليونان وثلاثمئة ألف');
    expect(
      amountInWords(125050, currency: 'دولار أمريكي'),
      'فقط ألف ومئتان وخمسون دولار أمريكي و50/100 لا غير',
    );
    final cent = currencyInfo('USD')!.subunit;
    expect(
      amountInWords(125050, currency: 'دولار أمريكي', subunit: cent),
      'فقط ألف ومئتان وخمسون دولار أمريكي وخمسون سنتًا لا غير',
    );
    expect(
      amountInWords(
        1205,
        currency: 'ليرة تركية',
        subunit: currencyInfo('TRY')!.subunit,
      ),
      'فقط اثنا عشر ليرة تركية وخمسة قروش لا غير',
    );
    expect(amountInWords(300, subunit: cent), 'فقط ثلاثة لا غير');
  });

  test('the report center builds every report, as PDF and Excel', () async {
    final dir = await Directory.systemTemp.createTemp('report_center_test');
    final db = await AppDatabase.open(
      path: '${dir.path}/r.db',
      factory: databaseFactoryFfiNoIsolate,
    );
    final ledger = Ledger(db.raw);
    await ledger.ensureSeeded();
    final books = Books(ledger);
    final reports = Reports(ledger);
    final parties = Parties(ledger, books);
    final trading = Trading(ledger, books);
    await trading.ensureItems();
    final posting = CyclePosting(ledger, db, parties);
    final deferred = Deferred(ledger, db, parties);
    final center = ReportCenter(
      ledger: ledger,
      books: books,
      reports: reports,
      parties: parties,
      trading: trading,
      deferred: deferred,
      posting: posting,
      db: db,
    );
    final main = (await ledger.byRole(Roles.mainFund)).id;
    final receipt = await books.receipt(
      fundId: main,
      fromAccountId: (await ledger.byRole(Roles.capital)).id,
      amount: 125050,
      memo: 'رأس المال',
    );
    await books.createFund('ليرة', currency: 'TRY', opening: 340000, rate: 34);
    final acc = await parties.add(
      PartyKind.accreditation,
      'المعتمد',
      code: 'A1',
    );
    await parties.debtToThem(acc.account.id, 5000, counterId: main);
    final cycle = await db.insertCycle(
      name: 'الدورة 1',
      managementRows: const [],
      agentRows: [
        ['ID', 'الاسم', 'C', 'الراتب'],
        ['1001', 'أ', '', '100'],
      ],
    );
    await posting.postAgent(
      cycle,
      receivedInId: main,
      accreditationId: acc.account.id,
    );

    final docs = [
      await center.partyList(PartyKind.accreditation, 'ش'),
      await center.fundsList('ش'),
      await center.movements('ش'),
      await center.profitSources('ش'),
      await center.reconciliation('ش'),
      await center.comprehensive('ش'),
      await center.cycleUnified(cycle, 'ش'),
      await center.voucher(receipt.id, 'ش'),
    ];
    final voucher = docs.last;
    expect(voucher.title, 'سند قبض رقم ${receipt.number}');
    expect(voucher.words, contains('ألف ومئتان وخمسون'));
    expect(voucher.words, contains('وخمسون سنتًا'));
    final recon = docs[4];
    final checks = recon.tables.last.rows;
    expect(checks.first.last, contains('✓'));

    final pdf = PdfReports(
      pw.Font.ttf(
        File(
          'assets/fonts/pdf/TajawalLorkPDF-Regular.ttf',
        ).readAsBytesSync().buffer.asByteData(),
      ),
      pw.Font.ttf(
        File(
          'assets/fonts/pdf/TajawalLorkPDF-Bold.ttf',
        ).readAsBytesSync().buffer.asByteData(),
      ),
    );
    for (final d in docs) {
      final bytes = await pdf.render(d);
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
      final x = excelReport(d);
      final book = Excel.decodeBytes(x);
      final sheet = book.tables.values.first;
      expect(sheet.maxRows, greaterThan(2));
    }
    // Amounts are numbers in Excel.
    final book = Excel.decodeBytes(excelReport(docs[1]));
    final cells = [
      for (final r in book.tables.values.first.rows)
        for (final c in r)
          if (c?.value is DoubleCellValue) (c!.value as DoubleCellValue).value,
    ];
    expect(cells, contains(1400.5));
    await db.close();
    await dir.delete(recursive: true);
  });
}
