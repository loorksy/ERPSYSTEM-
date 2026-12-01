import 'package:sqflite/sqflite.dart' show ConflictAlgorithm;

import 'chart.dart';
import 'ledger.dart';
import 'money.dart';

/// A fund (cash box, bank, wallet) with its balance.
typedef FundBalance = ({Account account, int balance});

/// A fund with its details (1.1): number, country, region, note and its
/// currency. A fund in another currency keeps its balance in that currency
/// ([fxBalance]) and its value in the books' currency ([balance]).
class FundInfo {
  const FundInfo({
    required this.account,
    required this.balance,
    this.fxBalance = 0,
    this.currency = '',
    this.number = '',
    this.country = '',
    this.region = '',
    this.note = '',
    this.main = false,
  });
  final Account account;
  final int balance;
  final int fxBalance;

  /// Empty = the books' currency.
  final String currency;
  final String number;
  final String country;
  final String region;
  final String note;
  final bool main;

  bool get foreign => currency.isNotEmpty;

  /// Units of the fund's currency per unit of the books' currency at cost
  /// (e.g. 34 = 34 TRY per USD); null when nothing is held.
  double? get averageRate =>
      foreign && balance > 0 && fxBalance > 0 ? fxBalance / balance : null;
}

/// An amount on a fund: its value in the books ([base]) and, for a fund
/// in another currency, the amount in that currency ([fx]).
class FundAmount {
  const FundAmount(this.base, [this.fx]);
  final int base;
  final int? fx;
}

/// The everyday operations of the books, each one balanced entry.
///
/// Fixes over the web ERP (see `docs/ACCOUNTING.md`):
/// - a fund cannot go below zero (the web ERP checked this in some screens
///   only);
/// - a fund transfer with a fee posts the fee as an expense instead of
///   losing it;
/// - profit is not mirrored into a «صندوق الربح»: it is the revenue minus
///   the expenses of the period, in the income statement;
/// - deleting is a reversing entry, so balances and reports always agree.
class Books {
  Books(this.ledger);
  final Ledger ledger;

  // ---------------------------------------------------------------- funds

  Future<List<FundBalance>> funds({bool archived = false}) async {
    final list = await ledger.childrenOfRole(Roles.funds, archived: archived);
    final b = await ledger.balances();
    return [for (final a in list) (account: a, balance: b[a.id] ?? 0)];
  }

  /// The funds kept in the books' currency (the operations that move
  /// money without a rate: cycles, trading, payment due…).
  Future<List<FundBalance>> baseFunds({bool archived = false}) async {
    final foreign = await ledger.foreignFunds();
    return [
      for (final f in await funds(archived: archived))
        if (!foreign.containsKey(f.account.id)) f,
    ];
  }

  /// Sets the books' currency (a label: amounts are not converted). It
  /// cannot be the currency of a fund kept in another currency.
  Future<void> setBaseCurrency(String code) async {
    final c = code.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(c)) {
      throw LedgerException('رمز العملة ثلاثة أحرف لاتينية، مثل USD');
    }
    final foreign = await ledger.foreignFunds();
    if (foreign.values.contains(c)) {
      throw LedgerException(
        'يوجد صندوق بعملة $c؛ لا تكون عملة الدفاتر نفسها عملة صندوق آخر',
      );
    }
    await ledger.setSetting('currency_code', c);
  }

  /// The funds with their details and currencies.
  Future<List<FundInfo>> fundInfos({bool archived = false}) async {
    final list = await ledger.childrenOfRole(Roles.funds, archived: archived);
    final b = await ledger.balances();
    final rows = await ledger.db.query('acc_funds');
    final byId = {for (final r in rows) r['account_id'] as int: r};
    final foreign = await ledger.foreignFunds();
    return [
      for (final a in list)
        FundInfo(
          account: a,
          balance: b[a.id] ?? 0,
          fxBalance:
              foreign.containsKey(a.id)
                  ? await ledger.fxBalanceOf(a.id)
                  : (b[a.id] ?? 0),
          currency: foreign[a.id] ?? '',
          number: (byId[a.id]?['number'] as String?) ?? '',
          country: (byId[a.id]?['country'] as String?) ?? '',
          region: (byId[a.id]?['region'] as String?) ?? '',
          note: (byId[a.id]?['note'] as String?) ?? '',
          main: a.role == Roles.mainFund,
        ),
    ];
  }

  Future<FundInfo?> fundInfo(int id) async =>
      (await fundInfos(
        archived: true,
      )).where((f) => f.account.id == id).firstOrNull;

  /// The currency of a fund; empty for the books' currency.
  Future<String> currencyOf(int fundId) async =>
      (await ledger.foreignFunds())[fundId] ?? '';

  /// Saves a fund's details. Its currency changes only while it has no
  /// entries (its amounts in that currency would be lost otherwise).
  Future<void> saveFundInfo(
    int fundId, {
    String number = '',
    String country = '',
    String region = '',
    String note = '',
    String? currency,
  }) async {
    final rows = await ledger.db.query(
      'acc_funds',
      where: 'account_id = ?',
      whereArgs: [fundId],
    );
    final old = rows.isEmpty ? '' : rows.first['currency'] as String;
    final base = await ledger.baseCurrency();
    var cur = (currency ?? old).trim().toUpperCase();
    if (cur == base) cur = '';
    if (cur != old) {
      final used = await ledger.db.query(
        'acc_lines',
        columns: ['id'],
        where: 'account_id = ?',
        whereArgs: [fundId],
        limit: 1,
      );
      if (used.isNotEmpty) {
        throw LedgerException(
          'على الصندوق قيود؛ لا تتغير عملته. أنشئ صندوقًا جديدًا بالعملة الأخرى',
        );
      }
    }
    await ledger.db.insert('acc_funds', {
      'account_id': fundId,
      'number': number.trim(),
      'country': country.trim(),
      'region': region.trim(),
      'note': note.trim(),
      'currency': cur,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Makes [fundId] the main fund (the default of the forms). It must be a
  /// fund in the books' currency.
  Future<void> setMainFund(int fundId) async {
    final funds = await ledger.childrenOfRole(Roles.funds, archived: true);
    final f = funds.where((a) => a.id == fundId).firstOrNull;
    if (f == null) throw LedgerException('اختر صندوقًا');
    if (f.archived) throw LedgerException('الصندوق مؤرشف');
    if ((await currencyOf(fundId)).isNotEmpty) {
      throw LedgerException('الصندوق الرئيسي يكون بعملة الدفاتر');
    }
    await ledger.db.transaction((txn) async {
      await txn.update(
        'acc_accounts',
        {'role': null},
        where: 'role = ?',
        whereArgs: [Roles.mainFund],
      );
      await txn.update(
        'acc_accounts',
        {'role': Roles.mainFund},
        where: 'id = ?',
        whereArgs: [fundId],
      );
    });
  }

  /// A new fund under «النقدية والصناديق», with an optional opening balance
  /// (credited to «أرصدة افتتاحية»). A fund in another [currency] takes its
  /// opening in that currency with the [rate] (units per unit of the
  /// books' currency).
  Future<Account> createFund(
    String name, {
    int opening = 0,
    String? date,
    String note = '',
    String currency = '',
    double? rate,
    String number = '',
    String country = '',
    String region = '',
  }) async {
    final group = await ledger.byRole(Roles.funds);
    final existing = await ledger.childrenOfRole(Roles.funds, archived: true);
    if (existing.any((a) => a.name.trim() == name.trim())) {
      throw LedgerException('يوجد صندوق بهذا الاسم');
    }
    if (opening < 0) {
      throw LedgerException('الرصيد الافتتاحي للصندوق لا يكون سالبًا');
    }
    final base = await ledger.baseCurrency();
    final cur =
        currency.trim().toUpperCase() == base
            ? ''
            : currency.trim().toUpperCase();
    if (cur.isNotEmpty && opening > 0 && (rate == null || rate <= 0)) {
      throw LedgerException('اكتب سعر الصرف للرصيد الافتتاحي');
    }
    final fund = await ledger.addAccount(
      name: name,
      parentId: group.id,
      note: note,
    );
    await saveFundInfo(
      fund.id,
      number: number,
      country: country,
      region: region,
      note: note,
      currency: cur,
    );
    if (opening > 0) {
      final eq = await ledger.byRole(Roles.opening);
      final value = cur.isEmpty ? opening : (opening / rate!).round();
      await ledger.post(
        EntryDraft(
          date: date ?? Ledger.today(),
          memo: 'رصيد افتتاحي — ${fund.name}',
          kind: EntryKind.opening,
          meta:
              cur.isEmpty
                  ? null
                  : {'currency': cur, 'fx': opening, 'rate': rate},
          lines: [
            JournalLine(
              accountId: fund.id,
              debit: value,
              fxAmount: cur.isEmpty ? null : opening,
            ),
            JournalLine(accountId: eq.id, credit: value),
          ],
        ),
      );
    }
    return fund;
  }

  void _positive(int amount) {
    if (amount <= 0) throw LedgerException('اكتب مبلغًا أكبر من صفر');
  }

  /// [amount] on a fund, in the fund's currency. Money in a foreign fund is
  /// valued at [rate]; money out of it at its average cost (so its value
  /// follows what is left; «إعادة تقييم» brings it to a new rate). A fund
  /// in the books' currency must cover what leaves it.
  Future<FundAmount> fundSide(
    int fundId,
    int amount, {
    required bool inflow,
    double? rate,
  }) async {
    final a = await ledger.account(fundId);
    if (a == null) throw LedgerException('الصندوق غير موجود');
    final cur = await currencyOf(fundId);
    if (cur.isEmpty) {
      if (!inflow) {
        final bal = await ledger.balanceOf(fundId);
        if (bal < amount) {
          throw LedgerException(
            'رصيد «${a.name}» ${formatCents(bal)} لا يكفي لـ ${formatCents(amount)}',
          );
        }
      }
      return FundAmount(amount);
    }
    if (inflow) {
      if (rate == null || rate <= 0) throw LedgerException('اكتب سعر صرف $cur');
      final base = (amount / rate).round();
      if (base <= 0) throw LedgerException('المبلغ صغير جدًا بهذا السعر');
      return FundAmount(base, amount);
    }
    final fx = await ledger.fxBalanceOf(fundId);
    if (fx < amount) {
      throw LedgerException(
        'رصيد «${a.name}» ${formatCents(fx)} $cur لا يكفي لـ ${formatCents(amount)} $cur',
      );
    }
    final bal = await ledger.balanceOf(fundId);
    final base = amount == fx ? bal : (bal * amount / fx).round();
    return FundAmount(base, amount);
  }

  /// Moves [amount] (in the source fund's currency) from one fund to
  /// another; a [fee] paid from the source fund goes to «عمولات ومصاريف
  /// التحويل». Between funds of different currencies this is an exchange:
  /// [toAmount] is what the other fund receives in its currency, and the
  /// difference with the cost of what left is «أرباح / خسائر فرق التصريف».
  Future<JournalEntry> transfer({
    required int fromId,
    required int toId,
    required int amount,
    int? toAmount,
    int fee = 0,
    String? date,
    String memo = '',
  }) async {
    _positive(amount);
    if (fromId == toId) throw LedgerException('اختر صندوقين مختلفين');
    if (fee < 0) throw LedgerException('العمولة لا تكون سالبة');
    final from = (await ledger.account(fromId))!;
    final to = (await ledger.account(toId))!;
    final fromCur = await currencyOf(fromId);
    final toCur = await currencyOf(toId);
    final out = await fundSide(fromId, amount + fee, inflow: false);
    final feeBase = fee == 0 ? 0 : (out.base * fee / (amount + fee)).round();
    final moveBase = out.base - feeBase;
    final received = toCur == fromCur ? (toAmount ?? amount) : toAmount;
    if (received == null || received <= 0) {
      throw LedgerException('اكتب المبلغ الذي يصل إلى «${to.name}»');
    }
    // What arrives: in the books' currency it is its own value; in another
    // currency it carries the cost of what left.
    final inBase = toCur.isEmpty ? received : moveBase;
    final diff = inBase - moveBase;
    final rev = await ledger.byRole(Roles.revFx);
    final exp = await ledger.byRole(Roles.expFx);
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo:
            memo.trim().isEmpty
                ? (fromCur == toCur
                    ? 'تحويل من ${from.name} إلى ${to.name}'
                    : 'صرف عملة من ${from.name} إلى ${to.name}')
                : memo.trim(),
        kind: EntryKind.transfer,
        ref: 'fund_transfer',
        meta:
            fromCur == toCur && fromCur.isEmpty
                ? null
                : {
                  'from': amount,
                  'fromCurrency': fromCur,
                  'to': received,
                  'toCurrency': toCur,
                  if (diff != 0) 'difference': diff,
                },
        lines: [
          JournalLine(
            accountId: toId,
            debit: inBase,
            fxAmount: toCur.isEmpty ? null : received,
          ),
          if (feeBase > 0)
            JournalLine(
              accountId: (await ledger.byRole(Roles.expTransferFees)).id,
              debit: feeBase,
              memo: 'عمولة التحويل',
            ),
          if (diff < 0)
            JournalLine(accountId: exp.id, debit: -diff, memo: 'فرق صرف'),
          JournalLine(accountId: fromId, credit: out.base, fxAmount: out.fx),
          if (diff > 0)
            JournalLine(accountId: rev.id, credit: diff, memo: 'فرق صرف'),
        ],
      ),
    );
  }

  /// Money in: debit the fund, credit [fromAccountId] (a revenue, a
  /// customer we are owed by, the capital…). For a fund in another
  /// currency [amount] is in that currency, valued at [rate].
  Future<JournalEntry> receipt({
    required int fundId,
    required int fromAccountId,
    required int amount,
    String? date,
    required String memo,
    double? rate,
  }) async {
    _positive(amount);
    if (fundId == fromAccountId) {
      throw LedgerException('اختر حسابًا مقابلًا غير الصندوق');
    }
    final side = await fundSide(fundId, amount, inflow: true, rate: rate);
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo: memo,
        kind: EntryKind.receipt,
        meta: side.fx == null ? null : {'fx': side.fx, 'rate': rate},
        lines: [
          JournalLine(accountId: fundId, debit: side.base, fxAmount: side.fx),
          JournalLine(accountId: fromAccountId, credit: side.base),
        ],
      ),
    );
  }

  /// Money out: debit [toAccountId] (a supplier we owe, an expense,
  /// drawings…), credit the fund. For a fund in another currency [amount]
  /// is in that currency, at its average cost.
  Future<JournalEntry> payment({
    required int fundId,
    required int toAccountId,
    required int amount,
    String? date,
    required String memo,
    String kind = EntryKind.payment,
  }) async {
    _positive(amount);
    if (fundId == toAccountId) {
      throw LedgerException('اختر حسابًا مقابلًا غير الصندوق');
    }
    final side = await fundSide(fundId, amount, inflow: false);
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo: memo,
        kind: kind,
        meta: side.fx == null ? null : {'fx': side.fx},
        lines: [
          JournalLine(accountId: toAccountId, debit: side.base),
          JournalLine(accountId: fundId, credit: side.base, fxAmount: side.fx),
        ],
      ),
    );
  }

  /// «إعادة تقييم»: values what a foreign-currency fund holds at [rate]
  /// (units per unit of the books' currency); the change is a gain or a
  /// loss of exchange.
  Future<JournalEntry> revalue(int fundId, double rate, {String? date}) async {
    if (rate <= 0) throw LedgerException('اكتب سعر الصرف');
    final cur = await currencyOf(fundId);
    if (cur.isEmpty) {
      throw LedgerException('إعادة التقييم للصناديق بعملة أخرى فقط');
    }
    final fx = await ledger.fxBalanceOf(fundId);
    final bal = await ledger.balanceOf(fundId);
    final target = (fx / rate).round();
    final delta = target - bal;
    if (delta == 0) throw LedgerException('القيمة مطابقة لهذا السعر');
    final a = (await ledger.account(fundId))!;
    final acc = await ledger.byRole(delta > 0 ? Roles.revFx : Roles.expFx);
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo: 'إعادة تقييم ${a.name} بسعر $rate $cur',
        kind: EntryKind.revaluation,
        meta: {'rate': rate, 'fx': fx, 'before': bal, 'after': target},
        lines:
            delta > 0
                ? [
                  JournalLine(accountId: fundId, debit: delta, fxAmount: 0),
                  JournalLine(accountId: acc.id, credit: delta),
                ]
                : [
                  JournalLine(accountId: acc.id, debit: -delta),
                  JournalLine(accountId: fundId, credit: -delta, fxAmount: 0),
                ],
      ),
    );
  }

  // ------------------------------------------------------------- expenses

  /// The expense categories (postable accounts under «مصاريف تشغيلية»).
  Future<List<Account>> expenseCategories() =>
      ledger.childrenOfRole(Roles.opex);

  Future<Account> addExpenseCategory(String name) async {
    final group = await ledger.byRole(Roles.opex);
    return ledger.addAccount(name: name, parentId: group.id);
  }

  /// An expense paid from a fund (in its currency for a foreign fund), or
  /// owed ([payableId], a supplier account) when not paid yet.
  Future<JournalEntry> expense({
    required int categoryId,
    required int amount,
    int? fundId,
    int? payableId,
    String? date,
    required String memo,
  }) async {
    _positive(amount);
    final cat = await ledger.account(categoryId);
    if (cat == null || cat.type != AccountType.expense) {
      throw LedgerException('اختر بند مصروف');
    }
    final credit = fundId ?? payableId;
    if (credit == null) {
      throw LedgerException('اختر الصندوق الذي دُفع منه المصروف');
    }
    final side =
        fundId == null
            ? FundAmount(amount)
            : await fundSide(fundId, amount, inflow: false);
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo: memo.trim().isEmpty ? cat.name : memo,
        kind: EntryKind.expense,
        meta: side.fx == null ? null : {'fx': side.fx},
        lines: [
          JournalLine(accountId: categoryId, debit: side.base),
          JournalLine(accountId: credit, credit: side.base, fxAmount: side.fx),
        ],
      ),
    );
  }

  // ------------------------------------------------------ opening balances

  /// One opening entry: [amounts] are signed debit-positive cents per
  /// account (an asset 500 → +500; a debt we owe 300 → −300); the
  /// difference goes to «أرصدة افتتاحية».
  Future<JournalEntry> openingBalances(
    Map<int, int> amounts, {
    String? date,
  }) async {
    final lines = <JournalLine>[];
    var net = 0;
    final foreign = await ledger.foreignFunds();
    for (final e in amounts.entries) {
      if (e.value == 0) continue;
      if (foreign.containsKey(e.key)) {
        throw LedgerException(
          'الصندوق بعملة ${foreign[e.key]}: سجّل رصيده الافتتاحي من صفحة الصندوق',
        );
      }
      net += e.value;
      lines.add(
        e.value > 0
            ? JournalLine(accountId: e.key, debit: e.value)
            : JournalLine(accountId: e.key, credit: -e.value),
      );
    }
    if (lines.isEmpty) throw LedgerException('اكتب رصيدًا واحدًا على الأقل');
    final eq = await ledger.byRole(Roles.opening);
    if (amounts.containsKey(eq.id)) {
      throw LedgerException('حساب «${eq.name}» يُحسب تلقائيًا');
    }
    if (net != 0) {
      lines.add(
        net > 0
            ? JournalLine(
              accountId: eq.id,
              credit: net,
              memo: 'فرق الأرصدة الافتتاحية',
            )
            : JournalLine(
              accountId: eq.id,
              debit: -net,
              memo: 'فرق الأرصدة الافتتاحية',
            ),
      );
    }
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo: 'أرصدة افتتاحية',
        kind: EntryKind.opening,
        lines: lines,
      ),
    );
  }

  // --------------------------------------------------------------- closing

  /// Revenue and expenses not yet closed, up to [date] (debit − credit per
  /// account; the closing entries already posted zero earlier years).
  Future<({Map<int, int> balances, int revenue, int expenses})> openResults(
    String date,
  ) async {
    final all = await ledger.accounts(archived: true);
    final b = await ledger.balances(to: date);
    final out = <int, int>{};
    var revenue = 0, expenses = 0;
    for (final a in all) {
      if (a.isGroup) continue;
      final v = b[a.id] ?? 0;
      if (v == 0) continue;
      if (a.type == AccountType.revenue) {
        out[a.id] = v;
        revenue -= v;
      } else if (a.type == AccountType.expense) {
        out[a.id] = v;
        expenses += v;
      }
    }
    return (balances: out, revenue: revenue, expenses: expenses);
  }

  /// The latest live closing entry.
  Future<JournalEntry?> lastClosing() async {
    final rows = await ledger.db.query(
      'acc_entries',
      columns: ['id'],
      where: 'kind = ? AND reversed_by_id IS NULL AND reverses_id IS NULL',
      whereArgs: [EntryKind.closing],
      orderBy: 'date DESC, number DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : ledger.entry(rows.first['id'] as int);
  }

  /// «إقفال السنة»: moves the revenue and expenses up to [date] to «الأرباح
  /// المحتجزة» in one entry (excluded from the income statement), then
  /// locks the period up to [date] when [lock].
  Future<JournalEntry> closeYear(
    String date, {
    bool lock = true,
    String memo = '',
  }) async {
    final last = await lastClosing();
    if (last != null && last.date.compareTo(date) >= 0) {
      throw LedgerException(
        'أُقفلت الدفاتر حتى ${last.date}؛ اختر تاريخًا بعده',
      );
    }
    final r = await openResults(date);
    if (r.balances.isEmpty) {
      throw LedgerException('لا إيرادات ولا مصاريف لإقفالها حتى $date');
    }
    final retained = await ledger.byRole(Roles.retained);
    final lines = <JournalLine>[
      for (final e in r.balances.entries)
        e.value < 0
            ? JournalLine(accountId: e.key, debit: -e.value)
            : JournalLine(accountId: e.key, credit: e.value),
    ];
    final net = r.revenue - r.expenses;
    if (net > 0) {
      lines.add(
        JournalLine(accountId: retained.id, credit: net, memo: 'صافي الربح'),
      );
    }
    if (net < 0) {
      lines.add(
        JournalLine(accountId: retained.id, debit: -net, memo: 'صافي الخسارة'),
      );
    }
    final e = await ledger.post(
      EntryDraft(
        date: date,
        memo:
            memo.trim().isEmpty
                ? 'إقفال الإيرادات والمصاريف حتى $date'
                : memo.trim(),
        kind: EntryKind.closing,
        meta: {'revenue': r.revenue, 'expenses': r.expenses, 'net': net},
        lines: lines,
      ),
    );
    if (lock) await ledger.setLockedUntil(date);
    return e;
  }
}
