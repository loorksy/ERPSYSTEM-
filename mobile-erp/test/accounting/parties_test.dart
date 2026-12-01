import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lork_erp/accounting/books.dart';
import 'package:lork_erp/accounting/chart.dart';
import 'package:lork_erp/accounting/ledger.dart';
import 'package:lork_erp/accounting/parties.dart';
import 'package:lork_erp/accounting/reports.dart';
import 'package:lork_erp/data/app_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final factory = databaseFactoryFfiNoIsolate;
  late Directory dir;
  late AppDatabase db;
  late Ledger ledger;
  late Books books;
  late Parties parties;
  late Reports reports;
  late int main;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('parties_test');
    db = await AppDatabase.open(path: '${dir.path}/b.db', factory: factory);
    ledger = Ledger(db.raw);
    await ledger.ensureSeeded();
    books = Books(ledger);
    parties = Parties(ledger, books);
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

  test('an accreditation has «لنا» and «علينا» accounts', () async {
    final a = await parties.add(
      PartyKind.accreditation,
      'معتمد حلب',
      code: 'A1',
      percentBp: 250,
      opening: -50000,
    );
    expect(a.account.code, startsWith('14'));
    expect(a.payable!.code, startsWith('23'));
    expect(a.payable!.name, 'معتمد حلب (علينا)');
    expect(a.balance, 0);
    expect(a.toThem, 50000);
    expect(a.net, -50000);
    expect(a.percent, 2.5);
    expect(
      () => parties.add(PartyKind.accreditation, 'معتمد حلب'),
      throwsA(isA<LedgerException>()),
    );
    // Other parties keep one netted account.
    final c = await parties.add(
      PartyKind.transferCompany,
      'الهرم',
      opening: -300,
    );
    expect(c.account.code, startsWith('15'));
    expect(c.separate, isFalse);
    expect(c.balance, -300);
    expect(c.toThem, 300);
    expect(
      (await parties.list(PartyKind.accreditation)).single.name,
      'معتمد حلب',
    );
    // Renaming renames both accounts.
    await parties.update(a, name: 'معتمد حلب الجديد');
    final again = (await parties.ofAccount(a.account.id))!;
    expect(again.payable!.name, 'معتمد حلب الجديد (علينا)');
    // The «علينا» account leads to the same party.
    expect((await parties.ofAccount(a.payable!.id))!.account.id, a.account.id);
  });

  test('salary with brokerage: the fund gets all, we owe the rest', () async {
    final a = await parties.add(PartyKind.accreditation, 'م');
    await parties.salaryWithBrokerage(
      a.account.id,
      100000,
      fundId: main,
      brokerageBp: 1000,
    );
    expect(await bal(main), 1000000 + 100000);
    expect(await bal(a.payable!.id), -90000);
    expect(await bal(a.account.id), 0);
    expect(await bal((await ledger.byRole(Roles.revAccBrokerage)).id), -10000);
  });

  test(
    'debt to them with discount; debt to us; pay; settle; transfer',
    () async {
      final a = await parties.add(PartyKind.accreditation, 'م');
      final t = await parties.add(PartyKind.transferCompany, 'ش');
      await parties.debtToThem(
        a.account.id,
        20000,
        counterId: main,
        discountBp: 500,
      );
      expect(await bal(a.payable!.id), -19000);
      expect(
        await bal((await ledger.byRole(Roles.revPayableDiscount)).id),
        -1000,
      );
      // «لنا» stays apart from «علينا».
      await parties.debtToUs(a.account.id, 5000, counterId: main);
      expect(await bal(a.account.id), 5000);
      expect(await bal(a.payable!.id), -19000);
      // Paying settles «علينا» first.
      await parties.pay(a.account.id, 14000, fundId: main);
      expect(await bal(a.payable!.id), -5000);
      expect(await bal(a.account.id), 5000);
      // «تسوية» settles one against the other, no cash.
      final cash = await bal(main);
      await parties.settleBuckets(a.account.id, 5000);
      expect(await bal(a.account.id), 0);
      expect(await bal(a.payable!.id), 0);
      expect(await bal(main), cash);
      expect(
        () => parties.settleBuckets(a.account.id, 1),
        throwsA(isA<LedgerException>()),
      );
      // Paying more than we owe: the rest is a debt to us.
      await parties.pay(a.account.id, 2000, fundId: main);
      expect(await bal(a.account.id), 2000);
      // A transfer company is one netted account.
      await parties.pay(t.account.id, 30000, fundId: main);
      await parties.transfer(t.account.id, a.account.id, 10000);
      expect(await bal(t.account.id), 20000);
      expect(await bal(a.account.id), 12000);
      await parties.receive(t.account.id, 20000, fundId: main, returned: true);
      expect(await bal(t.account.id), 0);
      expect(
        () => parties.pay(t.account.id, 99999999, fundId: main),
        throwsA(isA<LedgerException>()),
      );
    },
  );

  test(
    'crediting an accreditation that owes us: full, custom or defer',
    () async {
      final a = await parties.add(PartyKind.accreditation, 'م', opening: 30000);
      // No choice made: refused, like the web ERP's RECEIVABLE_OFFSET_REQUIRED.
      expect(
        () => parties.salaryWithBrokerage(
          a.account.id,
          100000,
          fundId: main,
          brokerageBp: 1000,
        ),
        throwsA(
          isA<LedgerException>().having(
            (e) => e.message,
            'message',
            Parties.offsetRequired,
          ),
        ),
      );
      // Defer: both stay.
      await parties.salaryWithBrokerage(
        a.account.id,
        100000,
        fundId: main,
        brokerageBp: 1000,
        offset: 0,
      );
      expect(await bal(a.account.id), 30000);
      expect(await bal(a.payable!.id), -90000);
      // Full: the debt is paid from the amount; the discount is on the rest.
      await parties.debtToThem(
        a.account.id,
        50000,
        counterId: main,
        offset: 30000,
        discountBp: 1000,
      );
      expect(await bal(a.account.id), 0);
      expect(await bal(a.payable!.id), -90000 - 18000); // (50000 − 30000) − 10%
      // Custom: part of a receipt pays the debt, the rest is a deposit.
      await parties.debtToUs(a.account.id, 8000, counterId: main);
      await parties.receive(a.account.id, 5000, fundId: main, offset: 3000);
      expect(await bal(a.account.id), 5000);
      expect(await bal(a.payable!.id), -108000 - 2000);
      // More than the debt or the amount: refused.
      expect(
        () => parties.receive(a.account.id, 1000, fundId: main, offset: 6000),
        throwsA(isA<LedgerException>()),
      );
      // Transfer out of an accreditation that owes us also asks.
      final t = await parties.add(PartyKind.transferCompany, 'ش');
      expect(
        () => parties.transfer(a.account.id, t.account.id, 1000),
        throwsA(isA<LedgerException>()),
      );
      await parties.transfer(a.account.id, t.account.id, 1000, offset: 1000);
      expect(await bal(a.account.id), 4000);
      expect(await bal(t.account.id), 1000);
      // No debt to us: no choice needed.
      final b = await parties.add(PartyKind.accreditation, 'ب');
      await parties.receive(b.account.id, 1000, fundId: main);
      expect(await bal(b.payable!.id), -1000);
      expect((await reports.balanceSheet()).balanced, isTrue);
    },
  );

  test('sub-agency cycle share and reward', () async {
    final s = await parties.add(
      PartyKind.subAgency,
      'وكالة النجوم',
      percentBp: 1000,
    );
    final a = await parties.add(PartyKind.accreditation, 'المعتمد الرئيسي');
    await parties.cycleShare(
      s.account.id,
      50000,
      counterId: a.account.id,
      companyBp: s.percentBp,
      cycle: 'الدورة 1',
    );
    expect(await bal(s.account.id), -45000);
    expect(await bal(a.account.id), 50000);
    expect(await bal((await ledger.byRole(Roles.revSubAgency)).id), -5000);
    await parties.reward(s.account.id, 2000);
    expect(await bal(s.account.id), -47000);
    await parties.reward(s.account.id, 1000, fundId: main);
    expect(await bal(s.account.id), -47000);
    expect(await bal((await ledger.byRole(Roles.expSubAgency)).id), 3000);
  });

  test('payment due lists what we owe and pays it from a fund', () async {
    final a = await parties.add(PartyKind.accreditation, 'م', opening: -30000);
    final s = await parties.add(PartyKind.subAgency, 'و', opening: -20000);
    await parties.add(PartyKind.accreditation, 'لنا', opening: 7000);
    // Owes us and is owed: still due (the two are not netted).
    final both = await parties.add(
      PartyKind.accreditation,
      'كلاهما',
      opening: 4000,
    );
    await parties.debtToThem(both.account.id, 1000, counterId: main, offset: 0);
    final due = await parties.paymentDue();
    expect(due.map((p) => p.name).toSet(), {'م', 'و', 'كلاهما'});
    final e = await parties.settle({
      a.account.id: 30000,
      s.account.id: 5000,
    }, fundId: main);
    expect(e.lines.length, 3);
    expect(await bal(a.payable!.id), 0);
    expect(await bal(a.account.id), 0);
    expect(await bal(s.account.id), -15000);
  });

  test('both balances show in the balance sheet and the dashboard', () async {
    await parties.add(PartyKind.accreditation, 'علينا', opening: -30000);
    await parties.add(PartyKind.transferCompany, 'لنا', opening: 12000);
    final x = await parties.add(
      PartyKind.accreditation,
      'الاثنان',
      opening: 5000,
    );
    await parties.debtToThem(x.account.id, 2000, counterId: main, offset: 0);
    final bs = await reports.balanceSheet();
    expect(bs.balanced, isTrue);
    expect(bs.liabilities.balance, 30000 + 2000);
    expect(bs.assets.balance, 1000000 + 2000 + 12000 + 5000);
    final d = await reports.dashboard();
    expect(d.receivables, 12000 + 5000);
    expect(d.payables, 30000 + 2000);
  });

  test('bulk balances create parties and one opening entry', () async {
    final rows = Parties.parseLines(
      'أحمد\t1,200\nسعيد 300.5\n\nسطر بلا مبلغ\nأحمد ٢٠٠',
    );
    expect(rows.length, 3);
    final r = await parties.importBalances(
      PartyKind.accreditation,
      rows,
      toUs: false,
    );
    expect(r.created, 2);
    final list = await parties.list(PartyKind.accreditation);
    expect(list.firstWhere((p) => p.name == 'أحمد').toThem, 140000);
    expect(list.firstWhere((p) => p.name == 'سعيد').toThem, 30050);
    await parties.importBalances(PartyKind.accreditation, [
      ('أحمد', 5000),
    ], toUs: true);
    final ahmad = (await parties.list(
      PartyKind.accreditation,
    )).firstWhere((p) => p.name == 'أحمد');
    expect(ahmad.toUs, 5000);
    expect(ahmad.toThem, 140000);
  });

  test('bulk balances from a sheet: code, name, amount', () async {
    final rows = Parties.parseTable([
      ['الكود', 'الاسم', 'الرصيد'],
      ['A1', 'مكتب النور', '1,500'],
      ['A2', 'مكتب الأمل', '٢٥٠٫٥'],
      ['', '', ''],
      ['A3', 'بلا مبلغ', 'x'],
      ['A1', 'مكتب النور', '100'],
    ]);
    expect(rows.length, 4);
    expect(rows.where((r) => r.valid).length, 3);
    expect(rows[2].error, 'مبلغ غير صالح');
    final r = await parties.importRows(
      PartyKind.accreditation,
      rows,
      toUs: false,
    );
    expect(r.created, 2);
    var list = await parties.list(PartyKind.accreditation);
    final nour = list.firstWhere((p) => p.code == 'A1');
    expect(nour.name, 'مكتب النور');
    expect(nour.toThem, 160000);
    expect(list.firstWhere((p) => p.code == 'A2').toThem, 25050);
    // Matched by code even when the name in the sheet changed.
    await parties.importRows(PartyKind.accreditation, [
      const ImportRow('A2', 'اسم آخر', 1000),
    ], toUs: true);
    list = await parties.list(PartyKind.accreditation);
    expect(list.length, 2);
    expect(list.firstWhere((p) => p.code == 'A2').toUs, 1000);
    // Tab-separated paste with a code column is read as a table.
    final pasted = Parties.parsePasted('B7\tوكيل\t300\nB8\tآخر\t20');
    expect(pasted.map((x) => x.code).toList(), ['B7', 'B8']);
    expect(pasted.first.amount, 30000);
  });

  test(
    'a v0.1 workspace that used code 14 still gets the new groups',
    () async {
      final assets = (await ledger.accounts()).firstWhere((a) => a.code == '1');
      // Simulate: drop the seeded group 14 and add a user group with code 14.
      final g = await ledger.byRole(Roles.accreditations);
      await db.raw.delete('acc_accounts', where: 'id = ?', whereArgs: [g.id]);
      await db.raw.insert('acc_accounts', {
        'code': '14',
        'name': 'سلف',
        'type': 'asset',
        'parent_id': assets.id,
        'is_group': 1,
        'system': 0,
        'created_at': 'x',
      });
      await ledger.ensureSeeded();
      final again = await ledger.byRole(Roles.accreditations);
      expect(again.code, isNot('14'));
      expect(again.parentId, assets.id);
    },
  );

  test('a 1.0.0 accreditation (one account) is split at start', () async {
    final group = await ledger.byRole(Roles.accreditations);
    final old = await ledger.addAccount(name: 'قديم', parentId: group.id);
    await ledger.post(
      EntryDraft(
        date: Ledger.today(),
        memo: 'علينا له',
        lines: [
          JournalLine(accountId: main, debit: 7000),
          JournalLine(accountId: old.id, credit: 7000),
        ],
      ),
    );
    final other = await ledger.addAccount(name: 'قديم لنا', parentId: group.id);
    await ledger.post(
      EntryDraft(
        date: Ledger.today(),
        memo: 'لنا عنده',
        lines: [
          JournalLine(accountId: other.id, debit: 3000),
          JournalLine(accountId: main, credit: 3000),
        ],
      ),
    );
    await parties.ensureSplit();
    final p = (await parties.ofAccount(old.id))!;
    expect(p.separate, isTrue);
    expect(p.toUs, 0);
    expect(p.toThem, 7000);
    final q = (await parties.ofAccount(other.id))!;
    expect(q.toUs, 3000);
    expect(q.toThem, 0);
    // Running it again changes nothing.
    final entries = (await ledger.entries(limit: 1000)).length;
    await parties.ensureSplit();
    expect((await ledger.entries(limit: 1000)).length, entries);
    expect((await parties.ofAccount(old.id))!.toThem, 7000);
    expect((await reports.balanceSheet()).balanced, isTrue);
  });
}
