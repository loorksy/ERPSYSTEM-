import 'package:sqflite/sqflite.dart';

import '../data/app_database.dart';
import '../erp/normalize.dart';
import '../erp/payroll_audit_engine.dart';
import 'chart.dart';
import 'ledger.dart';
import 'money.dart';
import 'parties.dart';

/// One deferred salary: a member of the agent sheet who is not audited in
/// that cycle (the web ERP's `deferred_salary_lines`). Cycle 0 holds what
/// was added by hand («إضافة» / «مكافأة»).
class DeferredLine {
  const DeferredLine({
    required this.id,
    required this.cycleId,
    required this.cycleName,
    required this.memberId,
    required this.amount,
    this.extraId = '',
    this.salaryBefore = 0,
    this.repaid = 0,
    this.source = '',
    this.updatedAt = '',
  });
  final int id;
  final int cycleId;
  final String cycleName;
  final String memberId;
  final String extraId;

  /// What is still deferred (cents).
  final int amount;

  /// The agent-sheet salary before the transfer discount (cents).
  final int salaryBefore;

  /// Taken from this salary already (a debt repaid, a deduction).
  final int repaid;
  final String source;
  final String updatedAt;
}

/// An event in a member's file (the web ERP's `member_profile_events`).
class MemberEvent {
  const MemberEvent({
    required this.id,
    required this.memberId,
    required this.kind,
    required this.amount,
    this.cycleId,
    this.note = '',
    this.createdAt = '',
  });
  final int id;
  final String memberId;
  final String kind;
  final int amount;
  final int? cycleId;
  final String note;
  final String createdAt;
}

abstract final class MemberEventKind {
  /// Added to what is deferred for the member (charged to the primary
  /// accreditation, as the web ERP).
  static const add = 'add';

  /// A reward: our expense, kept deferred for the member.
  static const reward = 'reward';

  /// Taken from a deferred salary by a deduction.
  static const deductDeferred = 'deduct_deferred';

  /// The part of a deduction that nothing deferred covered: a debt of the
  /// member, repaid from their next deferred salaries.
  static const deductDebt = 'deduct_debt';

  /// A debt repaid from a cycle's deferred salary.
  static const debtRepay = 'debt_repay';

  /// A deferred salary merged into another cycle (audited there).
  static const merge = 'merge';

  static String label(String k) => switch (k) {
    add => 'إضافة',
    reward => 'مكافأة',
    deductDeferred => 'خصم من المؤجل',
    deductDebt => 'خصم صار دينًا',
    debtRepay => 'سداد دين من راتب',
    merge => 'دمج في دورة',
    _ => k,
  };
}

/// «رصيد المؤجل» (1.1): the salaries of the members who are not audited,
/// per cycle, and what the members are owed or owe by adjustments.
///
/// In the books the lines are the detail of «رواتب الأعضاء المؤجلة»
/// (2201): [sync] posts the difference between the lines and that account
/// against the primary accreditation's «علينا» (the web ERP reduced that
/// balance in the same way, without an entry).
///
/// Fixes over the web ERP: rebuilding a cycle keeps what was already
/// taken from its salaries (a deduction, a repaid debt) and does not bring
/// back a merged salary; adjustments are kept in their own line (cycle 0)
/// so a rebuild does not erase them; a reward is our expense.
class Deferred {
  Deferred(this.ledger, this.db, this.parties);
  final Ledger ledger;
  final AppDatabase db;
  final Parties parties;

  Database get _db => ledger.db;

  static String _now() => DateTime.now().toIso8601String();

  // ------------------------------------------------- primary accreditation

  /// The accreditation the deferred salaries are carved from (its «لنا»
  /// account id); null when not chosen.
  Future<int?> primaryAccreditation() async =>
      int.tryParse(await ledger.setting('primary_accreditation') ?? '');

  Future<void> setPrimaryAccreditation(int? accountId) async {
    if (accountId != null) {
      final p = await parties.ofAccount(accountId);
      if (p == null || p.kind != PartyKind.accreditation) {
        throw LedgerException('اختر معتمدًا');
      }
      accountId = p.account.id;
    }
    await ledger.setSetting(
      'primary_accreditation',
      accountId == null ? null : '$accountId',
    );
  }

  // ---------------------------------------------------------------- reads

  Future<int> total() async {
    final r = await _db.rawQuery(
      'SELECT COALESCE(SUM(amount), 0) AS t FROM acc_deferred_lines',
    );
    return (r.first['t'] as num?)?.toInt() ?? 0;
  }

  /// What the deferred-salaries account holds (its credit balance).
  Future<int> held() async {
    final a = await ledger.byRole(Roles.deferredSalaries);
    return -await ledger.balanceOf(a.id);
  }

  Future<List<DeferredLine>> lines({int? cycleId, String? memberId}) async {
    final where = <String>[];
    final args = <Object?>[];
    if (cycleId != null) {
      where.add('l.cycle_id = ?');
      args.add(cycleId);
    }
    if (memberId != null) {
      where.add('l.member_id = ?');
      args.add(memberId);
    }
    final rows = await _db.rawQuery(
      'SELECT l.*, c.name AS cycle_name FROM acc_deferred_lines l '
      'LEFT JOIN financial_cycles c ON c.id = l.cycle_id '
      '${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} '
      'ORDER BY l.cycle_id DESC, l.member_id',
      args,
    );
    return [
      for (final r in rows)
        DeferredLine(
          id: r['id'] as int,
          cycleId: r['cycle_id'] as int,
          cycleName:
              (r['cycle_id'] as int) == 0
                  ? 'تعديلات'
                  : (((r['cycle_name'] as String?) ?? '').isEmpty
                      ? 'دورة #${r['cycle_id']}'
                      : r['cycle_name'] as String),
          memberId: r['member_id'] as String,
          extraId: (r['extra_id'] as String?) ?? '',
          amount: r['amount'] as int,
          salaryBefore: (r['salary_before'] as int?) ?? 0,
          repaid: (r['repaid'] as int?) ?? 0,
          source: (r['source'] as String?) ?? '',
          updatedAt: (r['updated_at'] as String?) ?? '',
        ),
    ];
  }

  Future<int> memberDeferred(String memberId) async {
    final r = await _db.rawQuery(
      'SELECT COALESCE(SUM(amount), 0) AS t FROM acc_deferred_lines WHERE member_id = ?',
      [memberId],
    );
    return (r.first['t'] as num?)?.toInt() ?? 0;
  }

  /// What the member owes from deductions not covered yet.
  Future<int> memberDebt(String memberId, [DatabaseExecutor? ex]) async {
    final r = await (ex ?? _db).rawQuery(
      'SELECT COALESCE(SUM(CASE kind WHEN ? THEN amount WHEN ? THEN -amount ELSE 0 END), 0) AS t '
      'FROM acc_member_events WHERE member_id = ?',
      [MemberEventKind.deductDebt, MemberEventKind.debtRepay, memberId],
    );
    final v = (r.first['t'] as num?)?.toInt() ?? 0;
    return v < 0 ? 0 : v;
  }

  Future<List<MemberEvent>> events(String memberId) async {
    final rows = await _db.query(
      'acc_member_events',
      where: 'member_id = ?',
      whereArgs: [memberId],
      orderBy: 'id DESC',
    );
    return [
      for (final r in rows)
        MemberEvent(
          id: r['id'] as int,
          memberId: r['member_id'] as String,
          kind: r['kind'] as String,
          amount: r['amount'] as int,
          cycleId: r['cycle_id'] as int?,
          note: (r['note'] as String?) ?? '',
          createdAt: (r['created_at'] as String?) ?? '',
        ),
    ];
  }

  static Future<void> _event(
    DatabaseExecutor ex,
    String memberId,
    String kind,
    int amount, {
    int? cycleId,
    String note = '',
  }) => ex.insert('acc_member_events', {
    'member_id': memberId,
    'kind': kind,
    'amount': amount,
    'cycle_id': cycleId,
    'note': note,
    'created_at': _now(),
  });

  // -------------------------------------------------------------- rebuild

  /// Rebuilds the deferred salaries of [cycleId] from its saved agent
  /// sheet: every member not audited («مدقق») with a salary after the
  /// transfer discount. Nothing is deferred before the cycle's first
  /// audit (the web ERP's rule). Then [sync].
  Future<({int lines, int total, bool pending})> rebuild(int cycleId) async {
    final cycle = await db.getCycleInfo(cycleId);
    if (cycle == null) throw LedgerException('الدورة غير موجودة');
    final cache = await db.getCycleCache(cycleId);
    Rows agent = cache?.agentData ?? const [];
    if (agent.isEmpty) {
      agent = (await db.getCycle(cycleId))?.agentRows ?? const [];
    }
    final cols = await db.getCycleColumns(cycleId);
    final idCol = columnLetterToIndex(cols.agentUserIdCol) ?? 0;
    final salaryCol = columnLetterToIndex(cols.agentSalaryCol) ?? 3;
    final audited = await db.auditedMemberIds(cycleId);
    final any = await _db.rawQuery(
      'SELECT 1 FROM payroll_user_audit_cache WHERE cycle_id = ? LIMIT 1',
      [cycleId],
    );
    final pending = any.isEmpty;
    // What each member already has taken from this cycle, or merged.
    final taken = <String, int>{};
    final merged = <String>{};
    for (final r in await _db.query(
      'acc_member_events',
      where: 'cycle_id = ? AND kind IN (?, ?, ?)',
      whereArgs: [
        cycleId,
        MemberEventKind.deductDeferred,
        MemberEventKind.debtRepay,
        MemberEventKind.merge,
      ],
    )) {
      final m = r['member_id'] as String;
      if (r['kind'] == MemberEventKind.merge) {
        merged.add(m);
      } else {
        taken[m] = (taken[m] ?? 0) + (r['amount'] as int);
      }
    }
    // One line per member (a member twice in the sheet: salaries summed).
    final salary = <String, ({int before, int after, String extra})>{};
    if (!pending) {
      for (var i = agent.isEmpty ? 0 : 1; i < agent.length; i++) {
        final row = agent[i];
        final id = normalizeUserId(cellAt(row, idCol));
        if (id.isEmpty || audited.contains(id) || merged.contains(id)) continue;
        final s = computeSalaryWithDiscount([
          cellAt(row, salaryCol),
        ], cycle.transferDiscountPct);
        final old = salary[id];
        salary[id] = (
          before: (old?.before ?? 0) + (s.before * centsPerUnit).round(),
          after: (old?.after ?? 0) + (s.after * centsPerUnit).round(),
          extra: old?.extra ?? (cellAt(row, 2) ?? '').trim(),
        );
      }
    }
    var count = 0, sum = 0;
    await _db.transaction((txn) async {
      await txn.delete(
        'acc_deferred_lines',
        where: 'cycle_id = ?',
        whereArgs: [cycleId],
      );
      for (final e in salary.entries) {
        final m = e.key;
        var amount = e.value.after - (taken[m] ?? 0);
        var repaid = taken[m] ?? 0;
        if (amount <= 0) continue;
        final debt = await memberDebt(m, txn);
        if (debt > 0) {
          final repay = debt < amount ? debt : amount;
          await _event(
            txn,
            m,
            MemberEventKind.debtRepay,
            repay,
            cycleId: cycleId,
            note: 'سداد دين سابق من راتب ${cycle.name}',
          );
          amount -= repay;
          repaid += repay;
        }
        if (amount <= 0) continue;
        await txn.insert('acc_deferred_lines', {
          'cycle_id': cycleId,
          'member_id': m,
          'extra_id': e.value.extra,
          'amount': amount,
          'salary_before': e.value.before,
          'repaid': repaid,
          'source': cache?.agentData != null ? 'google' : 'local',
          'updated_at': _now(),
        });
        count++;
        sum += amount;
      }
    });
    await sync();
    return (lines: count, total: sum, pending: pending);
  }

  // ---------------------------------------------------------- adjustments

  /// «إضافة» or «مكافأة» for a member: kept deferred for them (cycle 0).
  /// A reward is our expense; an addition is carved from the primary
  /// accreditation by [sync].
  Future<void> addToMember(
    String memberId,
    int amount, {
    bool reward = false,
    String note = '',
    String? date,
  }) async {
    final m = normalizeUserId(memberId);
    if (m.isEmpty) throw LedgerException('اكتب رقم المستخدم');
    if (amount <= 0) throw LedgerException('اكتب مبلغًا أكبر من صفر');
    if (reward) {
      final exp = await ledger.byRole(Roles.expMemberRewards);
      final held = await ledger.byRole(Roles.deferredSalaries);
      await ledger.transaction((txn) async {
        await ledger.postIn(
          txn,
          EntryDraft(
            date: date ?? Ledger.today(),
            memo:
                note.trim().isEmpty
                    ? 'مكافأة العضو $m (مؤجلة له)'
                    : note.trim(),
            kind: EntryKind.reward,
            ref: 'member:$m',
            lines: [
              JournalLine(accountId: exp.id, debit: amount),
              JournalLine(accountId: held.id, credit: amount, memo: m),
            ],
          ),
        );
        await _addLine(txn, m, amount);
        await _event(txn, m, MemberEventKind.reward, amount, note: note.trim());
      });
      return;
    }
    await _db.transaction((txn) async {
      await _addLine(txn, m, amount);
      await _event(txn, m, MemberEventKind.add, amount, note: note.trim());
    });
    await sync();
  }

  static Future<void> _addLine(
    DatabaseExecutor txn,
    String m,
    int amount,
  ) async {
    final rows = await txn.query(
      'acc_deferred_lines',
      where: 'cycle_id = 0 AND member_id = ?',
      whereArgs: [m],
    );
    if (rows.isEmpty) {
      await txn.insert('acc_deferred_lines', {
        'cycle_id': 0,
        'member_id': m,
        'amount': amount,
        'source': 'adjustment',
        'updated_at': _now(),
      });
    } else {
      await txn.update(
        'acc_deferred_lines',
        {
          'amount': (rows.first['amount'] as int) + amount,
          'updated_at': _now(),
        },
        where: 'id = ?',
        whereArgs: [rows.first['id']],
      );
    }
  }

  /// «خصم»: taken from what is deferred for the member (oldest cycle
  /// first); what nothing covers becomes their debt, repaid from their next
  /// deferred salaries. Returns (from deferred, as debt).
  Future<({int fromDeferred, int debt})> deduct(
    String memberId,
    int amount, {
    String note = '',
  }) async {
    final m = normalizeUserId(memberId);
    if (m.isEmpty) throw LedgerException('اكتب رقم المستخدم');
    if (amount <= 0) throw LedgerException('اكتب مبلغًا أكبر من صفر');
    var rest = amount;
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'acc_deferred_lines',
        where: 'member_id = ? AND amount > 0',
        whereArgs: [m],
        // Cycle salaries oldest first, the hand-added line (0) last.
        orderBy: 'CASE cycle_id WHEN 0 THEN 1 ELSE 0 END, cycle_id',
      );
      for (final r in rows) {
        if (rest <= 0) break;
        final bal = r['amount'] as int;
        final take = rest < bal ? rest : bal;
        rest -= take;
        final cycle = r['cycle_id'] as int;
        if (bal - take == 0) {
          await txn.delete(
            'acc_deferred_lines',
            where: 'id = ?',
            whereArgs: [r['id']],
          );
        } else {
          await txn.update(
            'acc_deferred_lines',
            {
              'amount': bal - take,
              'repaid': ((r['repaid'] as int?) ?? 0) + take,
              'updated_at': _now(),
            },
            where: 'id = ?',
            whereArgs: [r['id']],
          );
        }
        await _event(
          txn,
          m,
          MemberEventKind.deductDeferred,
          take,
          cycleId: cycle == 0 ? null : cycle,
          note: note.trim(),
        );
      }
      if (rest > 0) {
        await _event(
          txn,
          m,
          MemberEventKind.deductDebt,
          rest,
          note: note.trim(),
        );
      }
    });
    await sync();
    return (fromDeferred: amount - rest, debt: rest);
  }

  /// «دمج المؤجل»: every deferred salary of the member is merged into
  /// [targetCycleId], where the member becomes audited (the web ERP's
  /// `mergeMemberDeferredIntoCycle`). Returns the merged total.
  Future<int> merge(String memberId, int targetCycleId) async {
    final m = normalizeUserId(memberId);
    final target = await db.getCycleInfo(targetCycleId);
    if (target == null) throw LedgerException('الدورة المستهدفة غير موجودة');
    final list = await lines(memberId: m);
    if (list.isEmpty) {
      throw LedgerException('لا رواتب مؤجلة لهذا العضو');
    }
    final total = list.fold(0, (n, l) => n + l.amount);
    await _db.transaction((txn) async {
      for (final l in list) {
        await _event(
          txn,
          m,
          MemberEventKind.merge,
          l.amount,
          cycleId: l.cycleId == 0 ? null : l.cycleId,
          note: 'دُمج في ${target.name}',
        );
      }
      await txn.delete(
        'acc_deferred_lines',
        where: 'member_id = ?',
        whereArgs: [m],
      );
    });
    await db.saveUserAuditStatuses(targetCycleId, [
      AuditEntry(m, 'مدقق', 'deferred_merge', {
        'mergedFromCycleIds': [for (final l in list) l.cycleId],
        'consolidatedTotal': total / centsPerUnit,
      }),
    ]);
    await sync();
    return total;
  }

  // ----------------------------------------------------------------- sync

  /// Brings «رواتب الأعضاء المؤجلة» to the total of the lines with one
  /// entry against the primary accreditation's «علينا». Null when nothing
  /// changed or no primary accreditation is chosen.
  Future<JournalEntry?> sync({String? date}) async {
    final delta = await total() - await held();
    if (delta == 0) return null;
    final primary = await primaryAccreditation();
    if (primary == null) return null;
    final p = await parties.ofAccount(primary);
    if (p == null) return null;
    final owed = await Parties.owedAccount(ledger.db, primary);
    final acc = await ledger.byRole(Roles.deferredSalaries);
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo:
            delta > 0
                ? 'زيادة الرواتب المؤجلة ${formatCents(delta)} — تخفيض «علينا» لـ ${p.name}'
                : 'نقص الرواتب المؤجلة ${formatCents(-delta)} — زيادة «علينا» لـ ${p.name}',
        kind: EntryKind.deferred,
        ref: 'deferred',
        meta: {'delta': delta, 'accreditation': primary},
        lines:
            delta > 0
                ? [
                  JournalLine(accountId: owed, debit: delta),
                  JournalLine(accountId: acc.id, credit: delta),
                ]
                : [
                  JournalLine(accountId: acc.id, debit: -delta),
                  JournalLine(accountId: owed, credit: -delta),
                ],
      ),
    );
  }
}
