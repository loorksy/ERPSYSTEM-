import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'chart.dart';
import 'money.dart';

/// A posting that breaks a rule of the ledger (unbalanced, empty, a group
/// account…); the message is shown to the user as is.
class LedgerException implements Exception {
  LedgerException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One line of an account statement with the running balance.
class StatementLine {
  const StatementLine({
    required this.entryId,
    required this.number,
    required this.date,
    required this.memo,
    required this.kind,
    required this.debit,
    required this.credit,
    required this.balance,
    this.lineMemo = '',
    this.reversed = false,
    this.fx,
    this.fxBalance,
  });
  final int entryId;
  final int number;
  final String date;
  final String memo;
  final String kind;
  final int debit;
  final int credit;

  /// Debit minus credit after this line (signed, cents).
  final int balance;
  final String lineMemo;
  final bool reversed;

  /// For a foreign-currency fund: the movement in its currency (signed,
  /// debit positive) and the running balance in it.
  final int? fx;
  final int? fxBalance;
}

/// The double-entry ledger of a workspace (its own SQLite database).
///
/// Rules (the web ERP broke several of them, see README):
/// - an entry has two lines or more, every line is either a debit or a
///   credit, and the debits equal the credits;
/// - only postable (non-group, non-archived) accounts take lines;
/// - a posted entry never changes: cancelling posts a reversing entry and
///   links the two, and a reversed entry cannot be reversed again;
/// - every write runs in one transaction.
class Ledger {
  Ledger(this._db);
  final Database _db;

  static Future<void> createTables(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE acc_accounts (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      code TEXT NOT NULL UNIQUE,
      name TEXT NOT NULL,
      type TEXT NOT NULL,
      parent_id INTEGER REFERENCES acc_accounts(id),
      is_group INTEGER NOT NULL DEFAULT 0,
      role TEXT UNIQUE,
      system INTEGER NOT NULL DEFAULT 0,
      archived INTEGER NOT NULL DEFAULT 0,
      note TEXT,
      created_at TEXT NOT NULL)''');
    await db.execute('''CREATE TABLE acc_entries (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      number INTEGER NOT NULL UNIQUE,
      date TEXT NOT NULL,
      memo TEXT NOT NULL,
      kind TEXT NOT NULL,
      ref TEXT,
      reverses_id INTEGER REFERENCES acc_entries(id),
      reversed_by_id INTEGER REFERENCES acc_entries(id),
      created_at TEXT NOT NULL,
      meta TEXT)''');
    await db.execute(
      '''CREATE TABLE acc_lines (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      entry_id INTEGER NOT NULL REFERENCES acc_entries(id) ON DELETE CASCADE,
      account_id INTEGER NOT NULL REFERENCES acc_accounts(id),
      debit INTEGER NOT NULL DEFAULT 0,
      credit INTEGER NOT NULL DEFAULT 0,
      memo TEXT,
      CHECK (debit >= 0 AND credit >= 0 AND (debit = 0 OR credit = 0) AND debit + credit > 0))''',
    );
    await db.execute('CREATE INDEX acc_lines_account ON acc_lines(account_id)');
    await db.execute('CREATE INDEX acc_lines_entry ON acc_lines(entry_id)');
    await db.execute('CREATE INDEX acc_entries_date ON acc_entries(date)');
    await createV7Tables(db);
    await createV9Tables(db);
  }

  /// Schema 9 (1.1): foreign-currency amounts on lines, fund details,
  /// deferred salaries, sub-agency members per cycle and member events.
  static Future<void> createV9Tables(DatabaseExecutor db) async {
    await db.execute('ALTER TABLE acc_lines ADD COLUMN fx_amount INTEGER');
    await db.execute('''CREATE TABLE acc_funds (
      account_id INTEGER PRIMARY KEY REFERENCES acc_accounts(id),
      number TEXT NOT NULL DEFAULT '',
      country TEXT NOT NULL DEFAULT '',
      region TEXT NOT NULL DEFAULT '',
      currency TEXT NOT NULL DEFAULT '',
      note TEXT NOT NULL DEFAULT '')''');
    await db.execute('''CREATE TABLE acc_deferred_lines (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      cycle_id INTEGER NOT NULL,
      member_id TEXT NOT NULL,
      extra_id TEXT NOT NULL DEFAULT '',
      amount INTEGER NOT NULL,
      salary_before INTEGER NOT NULL DEFAULT 0,
      repaid INTEGER NOT NULL DEFAULT 0,
      source TEXT NOT NULL DEFAULT '',
      updated_at TEXT NOT NULL,
      UNIQUE (cycle_id, member_id))''');
    await db.execute(
      'CREATE INDEX acc_deferred_member ON acc_deferred_lines(member_id)',
    );
    await db.execute('''CREATE TABLE acc_agency_members (
      cycle_id INTEGER NOT NULL,
      party_account_id INTEGER NOT NULL REFERENCES acc_accounts(id),
      member_id TEXT NOT NULL,
      name TEXT NOT NULL DEFAULT '',
      w INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (cycle_id, party_account_id, member_id))''');
    await db.execute('''CREATE TABLE acc_member_events (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      member_id TEXT NOT NULL,
      kind TEXT NOT NULL,
      amount INTEGER NOT NULL DEFAULT 0,
      cycle_id INTEGER,
      note TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL)''');
    await db.execute(
      'CREATE INDEX acc_member_events_member ON acc_member_events(member_id)',
    );
  }

  /// Schema 7 (stage 2–3): parties and stock. Fresh databases get them from
  /// [createTables] too.
  static Future<void> createV7Tables(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE acc_parties (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      account_id INTEGER NOT NULL UNIQUE REFERENCES acc_accounts(id),
      kind TEXT NOT NULL,
      code TEXT,
      phone TEXT,
      percent INTEGER NOT NULL DEFAULT 0,
      note TEXT,
      pinned INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      payable_account_id INTEGER REFERENCES acc_accounts(id))''');
    await db.execute('''CREATE TABLE acc_items (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      account_id INTEGER NOT NULL UNIQUE REFERENCES acc_accounts(id),
      unit TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL)''');
    await db.execute('''CREATE TABLE acc_stock_moves (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      entry_id INTEGER NOT NULL REFERENCES acc_entries(id),
      item_id INTEGER NOT NULL REFERENCES acc_items(id),
      qty INTEGER NOT NULL,
      cost INTEGER NOT NULL,
      amount INTEGER NOT NULL DEFAULT 0,
      party_account_id INTEGER REFERENCES acc_accounts(id))''');
    await db.execute('CREATE INDEX acc_stock_item ON acc_stock_moves(item_id)');
    await db.execute('CREATE INDEX acc_entries_ref ON acc_entries(ref)');
  }

  /// Schema 8: an accreditation's «علينا» account, apart from its «لنا».
  static Future<void> upgradeTo8(DatabaseExecutor db) => db.execute(
    'ALTER TABLE acc_parties ADD COLUMN payable_account_id INTEGER REFERENCES acc_accounts(id)',
  );

  /// From schema 6: entry details ([JournalEntry.meta]) and the v7 tables.
  static Future<void> upgradeTo7(DatabaseExecutor db) async {
    await db.execute('ALTER TABLE acc_entries ADD COLUMN meta TEXT');
    await createV7Tables(db);
  }

  static String _now() => DateTime.now().toIso8601String();

  // ------------------------------------------------------- settings (kv)

  static Future<String?> _kv(DatabaseExecutor db, String key) async {
    final r = await db.query(
      'kv',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
    );
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  static Future<void> _setKv(DatabaseExecutor db, String key, String? value) =>
      db.insert('kv', {
        'key': key,
        'value': value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// Entries dated on or before this day are refused («إقفال الفترة»).
  Future<String?> lockedUntil([DatabaseExecutor? db]) async {
    final v = await _kv(db ?? _db, 'books_lock_until');
    return v == null || v.isEmpty ? null : v;
  }

  Future<void> setLockedUntil(String? date) =>
      _setKv(_db, 'books_lock_until', date);

  /// A setting of the books (kv of the workspace database).
  Future<String?> setting(String key) => _kv(_db, key);
  Future<void> setSetting(String key, String? value) => _setKv(_db, key, value);

  /// The base currency code (the books' currency), e.g. «USD».
  Future<String> baseCurrency([DatabaseExecutor? db]) async =>
      (await _kv(db ?? _db, 'currency_code')) ?? 'USD';

  /// Funds kept in another currency: account id → currency code.
  Future<Map<int, String>> foreignFunds([DatabaseExecutor? db]) async {
    final ex = db ?? _db;
    final base = await baseCurrency(ex);
    final rows = await ex.query(
      'acc_funds',
      columns: ['account_id', 'currency'],
    );
    return {
      for (final r in rows)
        if ((r['currency'] as String).isNotEmpty && r['currency'] != base)
          r['account_id'] as int: r['currency'] as String,
    };
  }

  /// The balance of a foreign-currency fund in its own currency.
  Future<int> fxBalanceOf(int accountId, {String? to}) async {
    final r = await _db.rawQuery(
      'SELECT COALESCE(SUM(CASE WHEN l.debit > 0 THEN l.fx_amount ELSE -l.fx_amount END), 0) AS b '
      'FROM acc_lines l JOIN acc_entries e ON e.id = l.entry_id '
      'WHERE l.account_id = ? AND l.fx_amount IS NOT NULL${to == null ? '' : ' AND e.date <= ?'}',
      [accountId, if (to != null) to],
    );
    return (r.first['b'] as num?)?.toInt() ?? 0;
  }

  static String today() {
    final d = DateTime.now();
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  // ------------------------------------------------------------ accounts

  /// Adds the accounts of [defaultChart] that are missing (by code); safe
  /// to run at every start, so later versions can add accounts.
  Future<void> ensureSeeded() async {
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'acc_accounts',
        columns: ['id', 'code', 'role'],
      );
      final byCode = {
        for (final r in rows) r['code'] as String: r['id'] as int,
      };
      final roles = {
        for (final r in rows)
          if (r['role'] != null) r['role'] as String: r['id'] as int,
      };
      // Default code → the account seeded for it (its children's parent).
      final seeded = <String, int>{};
      for (final (code, name, type, parent, group, role) in defaultChart) {
        if (role != null && roles.containsKey(role)) {
          seeded[code] = roles[role]!;
          continue;
        }
        var use = code;
        if (byCode.containsKey(code)) {
          // The code is the user's own account (added before this version
          // seeded it): keep theirs, seed this one under a free code.
          if (role == null) {
            seeded[code] = byCode[code]!;
            continue;
          }
          final prefix = code.substring(0, code.length - 1);
          use = [
            for (var n = 90; n < 100; n++) '$prefix$n',
          ].firstWhere((c) => !byCode.containsKey(c), orElse: () => '${code}9');
        }
        final id = await txn.insert('acc_accounts', {
          'code': use,
          'name': name,
          'type': type.name,
          'parent_id':
              parent == null ? null : (seeded[parent] ?? byCode[parent]),
          'is_group': group ? 1 : 0,
          'role': role,
          'system': 1,
          'created_at': _now(),
        });
        byCode[use] = id;
        seeded[code] = id;
        if (role != null) roles[role] = id;
      }
    });
  }

  Future<List<Account>> accounts({bool archived = false}) async {
    final rows = await _db.query(
      'acc_accounts',
      where: archived ? null : 'archived = 0',
      orderBy: 'code',
    );
    return rows.map(Account.fromRow).toList();
  }

  Future<Account?> account(int id) async {
    final rows = await _db.query(
      'acc_accounts',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : Account.fromRow(rows.first);
  }

  Future<Account> byRole(String role) async {
    final rows = await _db.query(
      'acc_accounts',
      where: 'role = ?',
      whereArgs: [role],
    );
    if (rows.isEmpty) {
      throw LedgerException('الحساب غير موجود في الشجرة ($role)');
    }
    return Account.fromRow(rows.first);
  }

  /// The postable accounts under the group of [role] (e.g. the funds).
  Future<List<Account>> childrenOfRole(
    String role, {
    bool archived = false,
  }) async {
    final group = await byRole(role);
    final all = await accounts(archived: archived);
    final ids = _descendants(all, group.id);
    return [
      for (final a in all)
        if (ids.contains(a.id) && !a.isGroup) a,
    ];
  }

  static Set<int> _descendants(List<Account> all, int root) {
    final out = <int>{root};
    var grew = true;
    while (grew) {
      grew = false;
      for (final a in all) {
        if (a.parentId != null && out.contains(a.parentId) && out.add(a.id)) {
          grew = true;
        }
      }
    }
    return out;
  }

  /// The next free code under [parent]: «1101» → «1102», a new group's
  /// first child gets «(parent)01».
  Future<String> nextCode(Account parent) async {
    final rows = await _db.query(
      'acc_accounts',
      columns: ['code'],
      where: 'parent_id = ?',
      whereArgs: [parent.id],
    );
    var max = 0;
    for (final r in rows) {
      final c = r['code'] as String;
      if (!c.startsWith(parent.code)) continue;
      final n = int.tryParse(c.substring(parent.code.length)) ?? 0;
      if (n > max) max = n;
    }
    final width = parent.code.length <= 1 ? 1 : 2;
    var next = max + 1;
    while (true) {
      final code = '${parent.code}${next.toString().padLeft(width, '0')}';
      final taken = await _db.query(
        'acc_accounts',
        columns: ['id'],
        where: 'code = ?',
        whereArgs: [code],
      );
      if (taken.isEmpty) return code;
      next++;
    }
  }

  /// A new account under [parentId] (its type is the parent's).
  Future<Account> addAccount({
    required String name,
    required int parentId,
    String? code,
    bool isGroup = false,
    String note = '',
    String? role,
  }) async {
    final n = name.trim();
    if (n.isEmpty) throw LedgerException('اكتب اسم الحساب');
    final parent = await account(parentId);
    if (parent == null) throw LedgerException('الحساب الأب غير موجود');
    if (!parent.isGroup) {
      throw LedgerException(
        '«${parent.name}» حساب فرعي يقبل القيود؛ اختر حسابًا رئيسيًا (مجموعة) ليكون الأب',
      );
    }
    final c =
        (code ?? '').trim().isEmpty ? await nextCode(parent) : code!.trim();
    final dup = await _db.query(
      'acc_accounts',
      columns: ['name'],
      where: 'code = ?',
      whereArgs: [c],
    );
    if (dup.isNotEmpty) {
      throw LedgerException('الرمز $c مستخدم للحساب «${dup.first['name']}»');
    }
    final id = await _db.insert('acc_accounts', {
      'code': c,
      'name': n,
      'type': parent.type.name,
      'parent_id': parent.id,
      'is_group': isGroup ? 1 : 0,
      'role': role,
      'system': 0,
      'note': note,
      'created_at': _now(),
    });
    return (await account(id))!;
  }

  Future<void> renameAccount(int id, String name, {String? note}) async {
    final n = name.trim();
    if (n.isEmpty) throw LedgerException('اكتب اسم الحساب');
    await _db.update(
      'acc_accounts',
      {'name': n, if (note != null) 'note': note},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Hides an account from pickers; only with a zero balance.
  Future<void> setArchived(int id, bool archived) async {
    final a = await account(id);
    if (a == null) return;
    if (archived) {
      if (a.role == Roles.mainFund) {
        throw LedgerException('لا يمكن أرشفة الصندوق الرئيسي');
      }
      final bal = await balanceOf(id);
      if (bal != 0) {
        throw LedgerException(
          'رصيد «${a.name}» ليس صفرًا؛ حوّله أولًا ثم أرشف الحساب',
        );
      }
    }
    await _db.update(
      'acc_accounts',
      {'archived': archived ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Deletes an account the user added that has no lines and no children.
  Future<void> deleteAccount(int id) async {
    final a = await account(id);
    if (a == null) return;
    if (a.system) {
      throw LedgerException(
        '«${a.name}» من حسابات النظام؛ يمكن تغيير اسمه لا حذفه',
      );
    }
    final kids = await _db.query(
      'acc_accounts',
      columns: ['id'],
      where: 'parent_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (kids.isNotEmpty) {
      throw LedgerException('للحساب حسابات فرعية؛ احذفها أولًا');
    }
    final used = await _db.query(
      'acc_lines',
      columns: ['id'],
      where: 'account_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (used.isNotEmpty) {
      throw LedgerException(
        'على الحساب قيود؛ يمكن أرشفته عندما يصبح رصيده صفرًا',
      );
    }
    // An accreditation's «علينا» goes with its «لنا» account.
    final asPayable = await _db.query(
      'acc_parties',
      columns: ['id'],
      where: 'payable_account_id = ?',
      whereArgs: [id],
    );
    if (asPayable.isNotEmpty) {
      throw LedgerException(
        'هذا حساب «علينا» لمعتمد؛ احذف المعتمد من حسابه «لنا»',
      );
    }
    final party = await _db.query(
      'acc_parties',
      columns: ['payable_account_id'],
      where: 'account_id = ?',
      whereArgs: [id],
    );
    final payable =
        party.isEmpty ? null : party.first['payable_account_id'] as int?;
    if (payable != null) {
      final payUsed = await _db.query(
        'acc_lines',
        columns: ['id'],
        where: 'account_id = ?',
        whereArgs: [payable],
        limit: 1,
      );
      if (payUsed.isNotEmpty) {
        throw LedgerException(
          'على حساب «علينا» للمعتمد قيود؛ يمكن أرشفته عندما يصبح رصيده صفرًا',
        );
      }
    }
    await _db.transaction((txn) async {
      // Rows of the modules built on the account (fund, party, item).
      await txn.delete('acc_funds', where: 'account_id = ?', whereArgs: [id]);
      await txn.delete('acc_parties', where: 'account_id = ?', whereArgs: [id]);
      await txn.delete('acc_items', where: 'account_id = ?', whereArgs: [id]);
      await txn.delete(
        'acc_agency_members',
        where: 'party_account_id = ?',
        whereArgs: [id],
      );
      if (payable != null) {
        await txn.delete('acc_accounts', where: 'id = ?', whereArgs: [payable]);
      }
      await txn.delete('acc_accounts', where: 'id = ?', whereArgs: [id]);
    });
  }

  // ------------------------------------------------------------- posting

  Future<JournalEntry> post(EntryDraft draft) =>
      _db.transaction((txn) => _post(txn, draft));

  /// Runs [action] in one transaction (several entries, or an entry and
  /// its stock moves, all or nothing).
  Future<T> transaction<T>(Future<T> Function(Transaction txn) action) =>
      _db.transaction(action);

  /// [post] inside a [transaction].
  Future<JournalEntry> postIn(Transaction txn, EntryDraft draft) =>
      _post(txn, draft);

  /// Checks run before an entry is reversed (e.g. stock that would go below
  /// zero); a guard throws [LedgerException] to refuse.
  final reverseGuards =
      <Future<void> Function(Transaction txn, JournalEntry e)>[];

  /// The raw database (for the modules built on the ledger).
  Database get db => _db;

  Future<JournalEntry> _post(
    Transaction txn,
    EntryDraft draft, {
    int? reverses,
  }) async {
    final memo = draft.memo.trim();
    if (memo.isEmpty) throw LedgerException('اكتب بيان القيد');
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(draft.date)) {
      throw LedgerException('تاريخ القيد غير صحيح');
    }
    final lock = await lockedUntil(txn);
    if (lock != null && draft.date.compareTo(lock) <= 0) {
      throw LedgerException(
        'الفترة حتى $lock مقفلة؛ اختر تاريخًا بعدها أو افتح الإقفال من الإعدادات',
      );
    }
    final lines = [
      for (final l in draft.lines)
        if (l.debit != 0 || l.credit != 0) l,
    ];
    if (lines.length < 2) throw LedgerException('القيد يحتاج سطرين على الأقل');
    var debit = 0, credit = 0;
    for (final l in lines) {
      if (l.debit < 0 || l.credit < 0) {
        throw LedgerException('المبالغ لا تكون سالبة');
      }
      if (l.debit > 0 && l.credit > 0) {
        throw LedgerException('السطر الواحد إما مدين أو دائن');
      }
      debit += l.debit;
      credit += l.credit;
    }
    if (debit != credit) {
      throw LedgerException(
        'القيد غير متوازن: المدين ${_fmt(debit)} والدائن ${_fmt(credit)}',
      );
    }
    final ids = {for (final l in lines) l.accountId}.toList();
    final rows = await txn.query(
      'acc_accounts',
      where: 'id IN (${List.filled(ids.length, '?').join(',')})',
      whereArgs: ids,
    );
    final byId = {for (final r in rows) r['id'] as int: Account.fromRow(r)};
    for (final id in ids) {
      final a = byId[id];
      if (a == null) throw LedgerException('حساب غير موجود في القيد');
      if (a.isGroup) {
        throw LedgerException('«${a.name}» حساب رئيسي؛ اختر حسابًا فرعيًا منه');
      }
      if (a.archived && reverses == null) {
        throw LedgerException('«${a.name}» مؤرشف');
      }
    }
    // A fund in another currency keeps its balance in that currency too:
    // each of its lines carries the amount in it.
    final foreign = await foreignFunds(txn);
    for (final l in lines) {
      final cur = foreign[l.accountId];
      if (cur != null && l.fxAmount == null) {
        throw LedgerException(
          '«${byId[l.accountId]!.name}» بعملة $cur: اكتب المبلغ بعملة الصندوق',
        );
      }
      if (l.fxAmount != null && l.fxAmount! < 0) {
        throw LedgerException('المبلغ بعملة الصندوق لا يكون سالبًا');
      }
    }
    final next = await txn.rawQuery(
      'SELECT COALESCE(MAX(number), 0) + 1 AS n FROM acc_entries',
    );
    final number = next.first['n'] as int;
    final id = await txn.insert('acc_entries', {
      'number': number,
      'date': draft.date,
      'memo': memo,
      'kind': draft.kind,
      'ref': draft.ref,
      'reverses_id': reverses,
      'created_at': _now(),
      'meta': draft.meta == null ? null : jsonEncode(draft.meta),
    });
    for (final l in lines) {
      await txn.insert('acc_lines', {
        'entry_id': id,
        'account_id': l.accountId,
        'debit': l.debit,
        'credit': l.credit,
        'memo': l.memo,
        'fx_amount': l.fxAmount,
      });
    }
    final row =
        (await txn.query(
          'acc_entries',
          where: 'id = ?',
          whereArgs: [id],
        )).first;
    return JournalEntry.fromRow(row, lines);
  }

  /// Cancels [entryId] with a reversing entry (debits and credits swapped)
  /// dated [date] (default today; a closing entry: its own date); the two
  /// are linked.
  Future<JournalEntry> reverse(int entryId, {String? date, String? memo}) =>
      _db.transaction((txn) async {
        final rows = await txn.query(
          'acc_entries',
          where: 'id = ?',
          whereArgs: [entryId],
        );
        if (rows.isEmpty) throw LedgerException('القيد غير موجود');
        final e = JournalEntry.fromRow(rows.first);
        if (e.reversedById != null) {
          throw LedgerException('القيد رقم ${e.number} مُلغى من قبل');
        }
        if (e.reversesId != null) {
          throw LedgerException('هذا قيد إلغاء؛ لا يُلغى');
        }
        final lines = await _lines(txn, entryId);
        for (final g in reverseGuards) {
          await g(txn, JournalEntry.fromRow(rows.first, lines));
        }
        // A closing is undone on its own date and stays out of the income
        // statement (so the closed year shows its result once, and the
        // year can be closed again).
        final closing = e.kind == EntryKind.closing;
        final rev = await _post(
          txn,
          EntryDraft(
            date: date ?? (closing ? e.date : today()),
            memo: memo ?? 'إلغاء القيد رقم ${e.number}: ${e.memo}',
            kind: closing ? EntryKind.closing : EntryKind.reversal,
            ref: e.ref,
            lines: [for (final l in lines) l.swapped],
          ),
          reverses: entryId,
        );
        await txn.update(
          'acc_entries',
          {'reversed_by_id': rev.id},
          where: 'id = ?',
          whereArgs: [entryId],
        );
        return rev;
      });

  // ------------------------------------------------------------- queries

  static Future<List<JournalLine>> _lines(
    DatabaseExecutor db,
    int entryId,
  ) async {
    final rows = await db.query(
      'acc_lines',
      where: 'entry_id = ?',
      whereArgs: [entryId],
      orderBy: 'id',
    );
    return [
      for (final r in rows)
        JournalLine(
          accountId: r['account_id'] as int,
          debit: r['debit'] as int,
          credit: r['credit'] as int,
          memo: (r['memo'] as String?) ?? '',
          fxAmount: r['fx_amount'] as int?,
        ),
    ];
  }

  Future<JournalEntry?> entry(int id) async {
    final rows = await _db.query(
      'acc_entries',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (rows.isEmpty) return null;
    return JournalEntry.fromRow(rows.first, await _lines(_db, id));
  }

  /// Entries newest first, optionally of one account, one kind, a range or
  /// matching [query].
  Future<List<JournalEntry>> entries({
    String? from,
    String? to,
    String? kind,
    int? accountId,
    Set<int>? anyAccount,
    String? query,
    int limit = 100,
    int offset = 0,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    final q = query?.trim() ?? '';
    if (q.isNotEmpty) {
      // «#12» is an entry number; a number is an amount (any line, or the
      // entry total) or a number; any text is looked for in the memos, the
      // reference and the names of the accounts of the entry.
      final number = RegExp(r'^#\s*(\d+)$').firstMatch(q);
      if (number != null) {
        where.add('e.number = ?');
        args.add(int.parse(number.group(1)!));
      } else {
        final like = '%$q%';
        final ors = <String>[
          'e.memo LIKE ?',
          'COALESCE(e.ref, \'\') LIKE ?',
          'EXISTS (SELECT 1 FROM acc_lines l JOIN acc_accounts a ON a.id = l.account_id '
              'WHERE l.entry_id = e.id AND (COALESCE(l.memo, \'\') LIKE ? OR a.name LIKE ?))',
        ];
        args.addAll([like, like, like, like]);
        final cents = parseCents(q);
        if (cents != null && cents > 0) {
          ors.add(
            'EXISTS (SELECT 1 FROM acc_lines l WHERE l.entry_id = e.id AND (l.debit = ? OR l.credit = ?))',
          );
          args.addAll([cents, cents]);
          if (RegExp(r'^\d+$').hasMatch(q)) {
            ors.add('e.number = ?');
            args.add(int.parse(q));
          }
        }
        where.add('(${ors.join(' OR ')})');
      }
    }
    if (from != null) {
      where.add('e.date >= ?');
      args.add(from);
    }
    if (to != null) {
      where.add('e.date <= ?');
      args.add(to);
    }
    if (kind != null) {
      where.add('e.kind = ?');
      args.add(kind);
    }
    if (accountId != null) {
      where.add(
        'EXISTS (SELECT 1 FROM acc_lines l WHERE l.entry_id = e.id AND l.account_id = ?)',
      );
      args.add(accountId);
    }
    if (anyAccount != null) {
      if (anyAccount.isEmpty) return const [];
      where.add(
        'EXISTS (SELECT 1 FROM acc_lines l WHERE l.entry_id = e.id AND l.account_id IN (${List.filled(anyAccount.length, '?').join(',')}))',
      );
      args.addAll(anyAccount);
    }
    final rows = await _db.rawQuery(
      'SELECT e.* FROM acc_entries e ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} '
      'ORDER BY e.date DESC, e.number DESC LIMIT ? OFFSET ?',
      [...args, limit, offset],
    );
    return [
      for (final r in rows)
        JournalEntry.fromRow(r, await _lines(_db, r['id'] as int)),
    ];
  }

  /// Debit minus credit per postable account, up to [to] (inclusive) and
  /// from [from] when given.
  Future<Map<int, int>> balances({
    String? from,
    String? to,
    Set<String> excludeKinds = const {},
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (excludeKinds.isNotEmpty) {
      where.add(
        'e.kind NOT IN (${List.filled(excludeKinds.length, '?').join(',')})',
      );
      args.addAll(excludeKinds);
    }
    if (from != null) {
      where.add('e.date >= ?');
      args.add(from);
    }
    if (to != null) {
      where.add('e.date <= ?');
      args.add(to);
    }
    final rows = await _db.rawQuery(
      'SELECT l.account_id AS a, SUM(l.debit) - SUM(l.credit) AS b '
      'FROM acc_lines l JOIN acc_entries e ON e.id = l.entry_id '
      '${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} GROUP BY l.account_id',
      args,
    );
    return {
      for (final r in rows) r['a'] as int: (r['b'] as num?)?.toInt() ?? 0,
    };
  }

  /// Debit minus credit of one account (and its children for a group).
  Future<int> balanceOf(int accountId, {String? to}) async {
    final all = await accounts(archived: true);
    final ids = _descendants(all, accountId);
    final b = await balances(to: to);
    var sum = 0;
    for (final id in ids) {
      sum += b[id] ?? 0;
    }
    return sum;
  }

  /// The lines of [accountId] in date order with the running balance; the
  /// opening balance is the sum before [from].
  Future<({int opening, List<StatementLine> lines})> statement(
    int accountId, {
    String? from,
    String? to,
  }) async {
    var opening = 0;
    if (from != null) {
      final r = await _db.rawQuery(
        'SELECT SUM(l.debit) - SUM(l.credit) AS b FROM acc_lines l JOIN acc_entries e ON e.id = l.entry_id '
        'WHERE l.account_id = ? AND e.date < ?',
        [accountId, from],
      );
      opening = (r.first['b'] as num?)?.toInt() ?? 0;
    }
    final where = ['l.account_id = ?'];
    final args = <Object?>[accountId];
    if (from != null) {
      where.add('e.date >= ?');
      args.add(from);
    }
    if (to != null) {
      where.add('e.date <= ?');
      args.add(to);
    }
    final rows = await _db.rawQuery(
      'SELECT e.id, e.number, e.date, e.memo, e.kind, e.reversed_by_id, l.debit, l.credit, l.memo AS lmemo, l.fx_amount '
      'FROM acc_lines l JOIN acc_entries e ON e.id = l.entry_id WHERE ${where.join(' AND ')} '
      'ORDER BY e.date, e.number, l.id',
      args,
    );
    var running = opening;
    final foreign = (await foreignFunds()).containsKey(accountId);
    var fxRunning =
        foreign && from != null
            ? await fxBalanceOf(accountId, to: _dayBefore(from))
            : 0;
    final out = <StatementLine>[];
    for (final r in rows) {
      final d = r['debit'] as int;
      final c = r['credit'] as int;
      running += d - c;
      final fxRaw = r['fx_amount'] as int?;
      final fx = fxRaw == null ? null : (d > 0 ? fxRaw : -fxRaw);
      if (fx != null) fxRunning += fx;
      out.add(
        StatementLine(
          entryId: r['id'] as int,
          number: r['number'] as int,
          date: r['date'] as String,
          memo: r['memo'] as String,
          kind: r['kind'] as String,
          debit: d,
          credit: c,
          balance: running,
          lineMemo: (r['lmemo'] as String?) ?? '',
          reversed: r['reversed_by_id'] != null,
          fx: fx,
          fxBalance: foreign ? fxRunning : null,
        ),
      );
    }
    return (opening: opening, lines: out);
  }

  static String _dayBefore(String iso) {
    final d = DateTime.parse(iso).subtract(const Duration(days: 1));
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  static String _fmt(int cents) {
    final neg = cents < 0;
    final a = cents.abs();
    return '${neg ? '-' : ''}${a ~/ 100}.${(a % 100).toString().padLeft(2, '0')}';
  }
}
