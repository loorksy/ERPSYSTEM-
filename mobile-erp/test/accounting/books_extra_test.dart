import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lork_erp/accounting/books.dart';
import 'package:lork_erp/accounting/chart.dart';
import 'package:lork_erp/accounting/ledger.dart';
import 'package:lork_erp/accounting/parties.dart';
import 'package:lork_erp/accounting/reports.dart';
import 'package:lork_erp/accounting/trading.dart';
import 'package:lork_erp/data/app_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final factory = databaseFactoryFfiNoIsolate;
  late Directory dir;
  late AppDatabase db;
  late Ledger ledger;
  late Books books;
  late Reports reports;
  late int main;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('books_extra_test');
    db = await AppDatabase.open(path: '${dir.path}/b.db', factory: factory);
    ledger = Ledger(db.raw);
    await ledger.ensureSeeded();
    books = Books(ledger);
    reports = Reports(ledger);
    main = (await ledger.byRole(Roles.mainFund)).id;
    await books.receipt(
      fundId: main,
      fromAccountId: (await ledger.byRole(Roles.capital)).id,
      amount: 1000000,
      memo: 'رأس مال',
    );
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<int> bal(int id) => ledger.balanceOf(id);
  Future<int> role(String r) async => (await ledger.byRole(r)).id;

  group('foreign-currency funds', () {
    test('a TRY fund keeps its TRY balance and its USD value', () async {
      final tr = await books.createFund(
        'صندوق الليرة',
        currency: 'TRY',
        opening: 340000,
        rate: 34,
      );
      var f = (await books.fundInfo(tr.id))!;
      expect(f.foreign, isTrue);
      expect(f.fxBalance, 340000);
      expect(f.balance, 10000);
      expect(f.averageRate, 34);
      // In at 35: 3500 TRY = 100 USD.
      await books.receipt(
        fundId: tr.id,
        fromAccountId: await role(Roles.revOther),
        amount: 350000,
        rate: 35,
        memo: 'قبض',
      );
      f = (await books.fundInfo(tr.id))!;
      expect(f.fxBalance, 690000);
      expect(f.balance, 20000);
      // Out at average cost: half the TRY = half the value.
      await books.payment(
        fundId: tr.id,
        toAccountId: await role(Roles.drawings),
        amount: 345000,
        memo: 'سحب',
      );
      f = (await books.fundInfo(tr.id))!;
      expect(f.fxBalance, 345000);
      expect(f.balance, 10000);
      // No amount in TRY: refused.
      expect(
        () => ledger.post(
          EntryDraft(
            date: Ledger.today(),
            memo: 'x',
            lines: [
              JournalLine(accountId: tr.id, debit: 100),
              JournalLine(accountId: main, credit: 100),
            ],
          ),
        ),
        throwsA(isA<LedgerException>()),
      );
      // More than it holds: refused.
      expect(
        () => books.payment(
          fundId: tr.id,
          toAccountId: main,
          amount: 999999,
          memo: 'x',
        ),
        throwsA(isA<LedgerException>()),
      );
      // A reversal restores the TRY balance too.
      final e = await books.receipt(
        fundId: tr.id,
        fromAccountId: await role(Roles.revOther),
        amount: 34000,
        rate: 34,
        memo: 'y',
      );
      await ledger.reverse(e.id);
      expect(await ledger.fxBalanceOf(tr.id), 345000);
      expect((await reports.balanceSheet()).balanced, isTrue);
    });

    test('exchange between currencies posts the gain or loss', () async {
      final tr = await books.createFund('ليرة', currency: 'TRY');
      // 100 USD → 3,400 TRY: no gain, the TRY carries the cost.
      await books.transfer(
        fromId: main,
        toId: tr.id,
        amount: 10000,
        toAmount: 340000,
      );
      expect(await ledger.fxBalanceOf(tr.id), 340000);
      expect(await bal(tr.id), 10000);
      // 1,700 TRY (cost 50) → 52 USD: gain 2.
      await books.transfer(
        fromId: tr.id,
        toId: main,
        amount: 170000,
        toAmount: 5200,
      );
      expect(await bal(await role(Roles.revFx)), -200);
      expect(await ledger.fxBalanceOf(tr.id), 170000);
      expect(await bal(tr.id), 5000);
      // 1,700 TRY → 48 USD: loss 2.
      await books.transfer(
        fromId: tr.id,
        toId: main,
        amount: 170000,
        toAmount: 4800,
      );
      expect(await bal(await role(Roles.expFx)), 200);
      expect(await bal(tr.id), 0);
      expect(await ledger.fxBalanceOf(tr.id), 0);
      // Without what arrives: refused.
      expect(
        () => books.transfer(fromId: main, toId: tr.id, amount: 100),
        throwsA(isA<LedgerException>()),
      );
    });

    test('revaluation brings the value to a new rate', () async {
      final tr = await books.createFund(
        'ليرة',
        currency: 'TRY',
        opening: 340000,
        rate: 34,
      );
      await books.revalue(tr.id, 40);
      expect(await bal(tr.id), 8500);
      expect(await ledger.fxBalanceOf(tr.id), 340000);
      expect(await bal(await role(Roles.expFx)), 1500);
      expect(() => books.revalue(tr.id, 40), throwsA(isA<LedgerException>()));
      expect(() => books.revalue(main, 2), throwsA(isA<LedgerException>()));
    });

    test('party receipts and payments in a foreign fund', () async {
      final parties = Parties(ledger, books);
      final tr = await books.createFund(
        'ليرة',
        currency: 'TRY',
        opening: 340000,
        rate: 34,
      );
      final c = await parties.add(PartyKind.transferCompany, 'ش');
      await parties.receive(c.account.id, 68000, fundId: tr.id, rate: 34);
      expect(await bal(c.account.id), -2000);
      await parties.pay(c.account.id, 34000, fundId: tr.id);
      expect(await bal(c.account.id), -2000 + 1000);
      expect(await ledger.fxBalanceOf(tr.id), 340000 + 68000 - 34000);
    });

    test('the currency changes only while the fund is empty', () async {
      final f = await books.createFund('صندوق');
      await books.saveFundInfo(
        f.id,
        currency: 'EUR',
        number: '12',
        country: 'تركيا',
        region: 'غازي عنتاب',
      );
      var info = (await books.fundInfo(f.id))!;
      expect(info.currency, 'EUR');
      expect(info.country, 'تركيا');
      await books.receipt(
        fundId: f.id,
        fromAccountId: await role(Roles.revOther),
        amount: 9000,
        rate: 0.9,
        memo: 'x',
      );
      expect(
        () => books.saveFundInfo(f.id, currency: 'TRY'),
        throwsA(isA<LedgerException>()),
      );
      await books.saveFundInfo(f.id, currency: 'EUR', number: '13');
      info = (await books.fundInfo(f.id))!;
      expect(info.number, '13');
    });
  });

  test('the main fund can be changed', () async {
    final bank = await books.createFund('بنك');
    await books.setMainFund(bank.id);
    expect((await ledger.byRole(Roles.mainFund)).id, bank.id);
    expect((await books.fundInfo(main))!.main, isFalse);
    final tr = await books.createFund('ليرة', currency: 'TRY');
    expect(() => books.setMainFund(tr.id), throwsA(isA<LedgerException>()));
  });

  test(
    'year closing moves the result to retained earnings and locks',
    () async {
      final rev = await role(Roles.revAudit);
      final rent = (await books.expenseCategories()).firstWhere(
        (a) => a.name == 'إيجار',
      );
      await books.receipt(
        fundId: main,
        fromAccountId: rev,
        amount: 50000,
        memo: 'ربح',
        date: '2025-06-01',
      );
      await books.expense(
        categoryId: rent.id,
        fundId: main,
        amount: 20000,
        memo: 'إيجار',
        date: '2025-07-01',
      );
      final preview = await books.openResults('2025-12-31');
      expect(preview.revenue, 50000);
      expect(preview.expenses, 20000);
      await books.closeYear('2025-12-31');
      expect(await bal(rev), 0);
      expect(await bal(rent.id), 0);
      expect(await bal(await role(Roles.retained)), -30000);
      // The 2025 income statement still shows the year; the balance sheet
      // shows it in retained earnings.
      final inc = await reports.incomeStatement(
        from: '2025-01-01',
        to: '2025-12-31',
      );
      expect(inc.net, 30000);
      final bs = await reports.balanceSheet(date: '2025-12-31');
      expect(bs.earnings, 0);
      expect(bs.balanced, isTrue);
      // Locked: no posting on or before the closing date.
      expect(await ledger.lockedUntil(), '2025-12-31');
      expect(
        () => books.receipt(
          fundId: main,
          fromAccountId: rev,
          amount: 1,
          memo: 'متأخر',
          date: '2025-12-30',
        ),
        throwsA(isA<LedgerException>()),
      );
      expect(
        () => books.closeYear('2025-06-30'),
        throwsA(isA<LedgerException>()),
      );
      // The next year closes on its own.
      await books.receipt(
        fundId: main,
        fromAccountId: rev,
        amount: 1000,
        memo: 'ربح',
        date: '2026-02-01',
      );
      expect((await books.openResults('2026-12-31')).revenue, 1000);
      await ledger.setLockedUntil(null);
      await books.receipt(
        fundId: main,
        fromAccountId: rev,
        amount: 1,
        memo: 'بعد الفتح',
        date: '2025-12-30',
      );
      // Undoing the closing: on its own date, out of the income statement.
      final closing = (await books.lastClosing())!;
      final undo = await ledger.reverse(closing.id);
      expect(undo.date, '2025-12-31');
      expect(undo.kind, EntryKind.closing);
      expect(await books.lastClosing(), isNull);
      final again = await reports.incomeStatement(
        from: '2025-01-01',
        to: '2025-12-31',
      );
      expect(again.net, 30001);
      expect(await bal(await role(Roles.retained)), 0);
      expect((await books.openResults('2025-12-31')).revenue, 50001);
      await books.closeYear('2025-12-31');
      expect(await bal(await role(Roles.retained)), -30001);
    },
  );

  test(
    'stock count: shortage at average cost, surplus at a given cost',
    () async {
      final trading = Trading(ledger, books);
      await trading.ensureItems();
      final gold = (await trading.items()).first;
      await trading.buy(gold.id, 10000, 100000, payFromId: main);
      await trading.countStock(gold.id, 8000);
      var it = (await trading.item(gold.id))!;
      expect(it.qty, 8000);
      expect(it.value, 80000);
      expect(await bal(await role(Roles.expStockLoss)), 20000);
      await trading.countStock(gold.id, 9000, unitCost: 12000);
      it = (await trading.item(gold.id))!;
      expect(it.qty, 9000);
      expect(it.value, 92000);
      expect(await bal(await role(Roles.revStockGain)), -12000);
      expect(
        () => trading.countStock(gold.id, 9000),
        throwsA(isA<LedgerException>()),
      );
    },
  );

  test('journal search by memo, number or amount', () async {
    await books.receipt(
      fundId: main,
      fromAccountId: await role(Roles.revOther),
      amount: 12345,
      memo: 'دفعة من مكتب النور',
    );
    expect((await ledger.entries(query: 'النور')).single.total, 12345);
    expect(
      (await ledger.entries(query: '123.45')).single.memo,
      contains('النور'),
    );
    expect((await ledger.entries(query: '#2')).single.memo, contains('النور'));
    expect(await ledger.entries(query: 'لا يوجد'), isEmpty);
  });

  test('deleting an empty party removes its accounts and details', () async {
    final parties = Parties(ledger, books);
    final a = await parties.add(PartyKind.accreditation, 'مؤقت');
    await ledger.deleteAccount(a.account.id);
    expect(await ledger.account(a.account.id), isNull);
    expect(await ledger.account(a.payable!.id), isNull);
    final b = await parties.add(
      PartyKind.accreditation,
      'له قيد',
      opening: -100,
    );
    expect(
      () => ledger.deleteAccount(b.account.id),
      throwsA(isA<LedgerException>()),
    );
    expect(
      () => ledger.deleteAccount(b.payable!.id),
      throwsA(isA<LedgerException>()),
    );
  });
}
