import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lork_erp/accounting/books.dart';
import 'package:lork_erp/accounting/chart.dart';
import 'package:lork_erp/accounting/deferred.dart';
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
  late Parties parties;
  late Deferred deferred;
  late Reports reports;
  late Party primary;
  late int c1;
  late int c2;

  Future<int> held() => deferred.held();
  Future<int> owedToPrimary() async =>
      -await ledger.balanceOf(primary.payable!.id);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('deferred_test');
    db = await AppDatabase.open(path: '${dir.path}/d.db', factory: factory);
    ledger = Ledger(db.raw);
    await ledger.ensureSeeded();
    final books = Books(ledger);
    parties = Parties(ledger, books);
    deferred = Deferred(ledger, db, parties);
    reports = Reports(ledger);
    primary = await parties.add(PartyKind.accreditation, 'المعتمد الرئيسي');
    // We owe the primary accreditation 1,000 (its salaries).
    await parties.debtToThem(
      primary.account.id,
      100000,
      counterId: (await ledger.byRole(Roles.mainFund)).id,
    );
    c1 = await db.insertCycle(
      name: 'الدورة 1',
      transferDiscountPct: 10,
      managementRows: const [],
      agentRows: [
        ['ID', 'الاسم', 'C', 'الراتب'],
        ['1001', 'أ', 'x1', '100'],
        ['1002', 'ب', '', '50'],
        ['1003', 'ج', '', '20'],
        ['1003', 'ج', '', '10'],
      ],
    );
    c2 = await db.insertCycle(
      name: 'الدورة 2',
      transferDiscountPct: 0,
      managementRows: const [],
      agentRows: [
        ['ID', 'الاسم', 'C', 'الراتب'],
        ['1001', 'أ', '', '40'],
      ],
    );
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test('nothing is deferred before the first audit of a cycle', () async {
    final r = await deferred.rebuild(c1);
    expect(r.pending, isTrue);
    expect(await deferred.total(), 0);
  });

  test('unaudited members are deferred and carved from the primary', () async {
    await deferred.setPrimaryAccreditation(primary.account.id);
    await db.saveUserAuditStatuses(c1, const [
      AuditEntry('1002', 'مدقق', 'test', null),
    ]);
    final r = await deferred.rebuild(c1);
    // 1001: 100 − 10% = 90; 1003: (20 + 10) − 10% = 27.
    expect(r.lines, 2);
    expect(r.total, 9000 + 2700);
    final lines = await deferred.lines(cycleId: c1);
    expect(lines.firstWhere((l) => l.memberId == '1001').extraId, 'x1');
    expect(lines.firstWhere((l) => l.memberId == '1003').salaryBefore, 3000);
    // The books hold it, and we owe the primary that much less.
    expect(await held(), 11700);
    expect(await owedToPrimary(), 100000 - 11700);
    // Rebuilding again changes nothing.
    await deferred.rebuild(c1);
    expect(await held(), 11700);
    expect((await ledger.entries(kind: EntryKind.deferred)).length, 1);
    // 1001 audited: the line goes and the primary is owed it again.
    await db.saveUserAuditStatuses(c1, const [
      AuditEntry('1001', 'مدقق', 'test', null),
    ]);
    await deferred.rebuild(c1);
    expect(await deferred.total(), 2700);
    expect(await owedToPrimary(), 100000 - 2700);
    expect((await reports.trialBalance()).balanced, isTrue);
  });

  test('deduct, debt repaid from the next salary, add, reward', () async {
    await deferred.setPrimaryAccreditation(primary.account.id);
    await db.saveUserAuditStatuses(c1, const [
      AuditEntry('1002', 'مدقق', 'test', null),
    ]);
    await deferred.rebuild(c1);
    // 1001 has 90 deferred: a deduction of 100 takes 90, 10 is a debt.
    final d = await deferred.deduct('1001', 10000, note: 'غرامة');
    expect(d.fromDeferred, 9000);
    expect(d.debt, 1000);
    expect(await deferred.memberDeferred('1001'), 0);
    expect(await deferred.memberDebt('1001'), 1000);
    // A rebuild of cycle 1 does not bring the 90 back.
    await deferred.rebuild(c1);
    expect(await deferred.memberDeferred('1001'), 0);
    // Cycle 2: 40 for 1001, the 10 debt is repaid from it.
    await db.saveUserAuditStatuses(c2, const [
      AuditEntry('9999', 'مدقق', 'test', null),
    ]);
    await deferred.rebuild(c2);
    expect(await deferred.memberDeferred('1001'), 3000);
    expect(await deferred.memberDebt('1001'), 0);
    // Rebuilt again: the debt is not repaid twice.
    await deferred.rebuild(c2);
    expect(await deferred.memberDeferred('1001'), 3000);
    // An addition (charged to the primary) and a reward (our expense).
    await deferred.addToMember('1001', 500);
    await deferred.addToMember('1001', 700, reward: true);
    expect(await deferred.memberDeferred('1001'), 4200);
    expect(
      await ledger.balanceOf((await ledger.byRole(Roles.expMemberRewards)).id),
      700,
    );
    expect(await held(), await deferred.total());
    final kinds = [for (final e in await deferred.events('1001')) e.kind];
    expect(kinds, [
      MemberEventKind.reward,
      MemberEventKind.add,
      MemberEventKind.debtRepay,
      MemberEventKind.deductDebt,
      MemberEventKind.deductDeferred,
    ]);
  });

  test('merging into a cycle audits the member there for good', () async {
    await deferred.setPrimaryAccreditation(primary.account.id);
    await db.saveUserAuditStatuses(c1, const [
      AuditEntry('1002', 'مدقق', 'test', null),
    ]);
    await deferred.rebuild(c1);
    await deferred.addToMember('1003', 300);
    final total = await deferred.merge('1003', c2);
    expect(total, 2700 + 300);
    expect(await deferred.memberDeferred('1003'), 0);
    expect((await db.getUserAuditStatus(c2, '1003'))!.status, 'مدقق');
    // A rebuild of cycle 1 does not bring it back.
    await deferred.rebuild(c1);
    expect(await deferred.memberDeferred('1003'), 0);
    expect(await held(), await deferred.total());
    expect(() => deferred.merge('1003', c2), throwsA(isA<LedgerException>()));
  });

  test('without a primary accreditation nothing is posted', () async {
    await db.saveUserAuditStatuses(c1, const [
      AuditEntry('1002', 'مدقق', 'test', null),
    ]);
    await deferred.rebuild(c1);
    expect(await deferred.total(), 11700);
    expect(await held(), 0);
    // Choosing it posts the difference.
    await deferred.setPrimaryAccreditation(primary.account.id);
    await deferred.sync();
    expect(await held(), 11700);
    final fund = (await ledger.byRole(Roles.mainFund)).id;
    expect(
      () => deferred.setPrimaryAccreditation(fund),
      throwsA(isA<LedgerException>()),
    );
  });
}
