import 'package:sqflite/sqflite.dart';

import 'books.dart';
import 'chart.dart';
import 'ledger.dart';
import 'money.dart';

/// The kinds of parties (الأطراف) of the web ERP, each a group in the chart.
enum PartyKind {
  accreditation,
  transferCompany,
  subAgency,
  carrier,
  member,
  customer,
  supplier,
}

extension PartyKindX on PartyKind {
  String get label => switch (this) {
    PartyKind.accreditation => 'معتمد',
    PartyKind.transferCompany => 'شركة تحويل',
    PartyKind.subAgency => 'وكالة فرعية',
    PartyKind.carrier => 'وكالة شحن',
    PartyKind.member => 'عضو',
    PartyKind.customer => 'زبون',
    PartyKind.supplier => 'مورد',
  };

  String get plural => switch (this) {
    PartyKind.accreditation => 'المعتمدون',
    PartyKind.transferCompany => 'شركات التحويل',
    PartyKind.subAgency => 'الوكالات الفرعية',
    PartyKind.carrier => 'وكالات الشحن',
    PartyKind.member => 'ذمم الأعضاء',
    PartyKind.customer => 'الزبائن',
    PartyKind.supplier => 'الموردون',
  };

  /// The chart group the party's account sits under.
  String get groupRole => switch (this) {
    PartyKind.accreditation => Roles.accreditations,
    PartyKind.transferCompany => Roles.transferCompanies,
    PartyKind.subAgency => Roles.subAgencies,
    PartyKind.carrier => Roles.carriers,
    PartyKind.member => Roles.members,
    PartyKind.customer => Roles.receivables,
    PartyKind.supplier => Roles.payables,
  };

  /// «لنا» and «علينا» kept apart (two accounts) until the user settles
  /// them, like the web ERP's accreditation file.
  bool get separate => this == PartyKind.accreditation;

  /// The percentage a party of this kind keeps (shown on its forms).
  String? get percentLabel => switch (this) {
    PartyKind.accreditation => 'نسبة الوساطة الافتراضية',
    PartyKind.subAgency => 'نسبة الشركة من الأرباح',
    _ => null,
  };

  static PartyKind parse(String s) => PartyKind.values.firstWhere(
    (k) => k.name == s,
    orElse: () => PartyKind.customer,
  );

  static PartyKind? ofRole(String? role) {
    for (final k in PartyKind.values) {
      if (k.groupRole == role) return k;
    }
    return null;
  }
}

/// A party: its account in the chart plus details. [balance] is debit
/// minus credit of [account]: positive = «لنا» (they owe us), negative =
/// «علينا». An accreditation has a second account, [payable], for
/// «علينا»: the two are not netted until settled («تسوية»).
class Party {
  const Party({
    required this.id,
    required this.kind,
    required this.account,
    this.payable,
    this.code = '',
    this.phone = '',
    this.percentBp = 0,
    this.note = '',
    this.pinned = false,
    this.balance = 0,
    this.payableBalance = 0,
  });
  final int id;
  final PartyKind kind;

  /// The party's account («لنا» for an accreditation).
  final Account account;

  /// An accreditation's «علينا» account.
  final Account? payable;
  final String code;
  final String phone;

  /// Percentage in basis points (12.5% = 1250).
  final int percentBp;
  final String note;
  final bool pinned;
  final int balance;

  /// Debit minus credit of [payable] (≤ 0 normally).
  final int payableBalance;

  String get name => account.name;
  bool get separate => payable != null;

  /// What the party owes us.
  int get toUs => balance > 0 ? balance : 0;

  /// What we owe the party.
  int get toThem =>
      separate
          ? (payableBalance < 0 ? -payableBalance : 0)
          : (balance < 0 ? -balance : 0);

  /// «لنا» minus «علينا».
  int get net => balance + payableBalance;
  double get percent => percentBp / 100;

  /// The account a credit to the party goes to when not offset.
  int get owedAccountId => payable?.id ?? account.id;

  Party withBalances(int b, [int pb = 0]) => Party(
    id: id,
    kind: kind,
    account: account,
    payable: payable,
    code: code,
    phone: phone,
    percentBp: percentBp,
    note: note,
    pinned: pinned,
    balance: b,
    payableBalance: pb,
  );
}

/// «12.5» → 1250; null when not a percentage 0–100.
int? parsePercentBp(String text) {
  final c = parseCents(text);
  if (c == null || c < 0 || c > 10000) return null;
  return c;
}

/// [amount] × [bp] / 10000, rounded to the cent.
int percentOf(int amount, int bp) => (amount * bp / 10000).round();

/// The parties and their operations. Every operation is one balanced entry
/// with the party's account on one side and an account the user chose on
/// the other (the web ERP often changed a balance with no other side: a
/// «دين لنا» with nothing given, a delivery that zeroed a debt without
/// paying it…).
///
/// An accreditation keeps «لنا» and «علينا» apart (owner's decision,
/// 2026-11-23, as in the web ERP): when something is credited to an
/// accreditation that owes us, the user chooses how much of it settles that
/// debt ([offset]: «خصم كامل» / «مخصص» / «تأجيل» = 0); «تسوية» settles one
/// against the other later.
class Parties {
  Parties(this.ledger, this.books);
  final Ledger ledger;
  final Books books;

  Database get _db => ledger.db;

  static String ref(int accountId) => 'party:$accountId';

  /// Thrown when an accreditation owes us and the user has not chosen
  /// whether to deduct from that debt or defer (the web ERP's
  /// `RECEIVABLE_OFFSET_REQUIRED`).
  static const offsetRequired = 'اختر: خصم من دين لنا (كامل أو مخصص) أو تأجيل';

  /// The «علينا» account of [accountId] when it is a separate
  /// accreditation, else the account itself (for what is owed to a party).
  static Future<int> owedAccount(DatabaseExecutor db, int accountId) async {
    final r = await db.query(
      'acc_parties',
      columns: ['payable_account_id'],
      where: 'account_id = ?',
      whereArgs: [accountId],
    );
    return (r.isEmpty ? null : r.first['payable_account_id'] as int?) ??
        accountId;
  }

  Future<Party> _row(Map<String, Object?> r, Account a) async {
    final payId = r['payable_account_id'] as int?;
    return Party(
      id: r['id'] as int,
      kind: PartyKindX.parse(r['kind'] as String),
      account: a,
      payable: payId == null ? null : await ledger.account(payId),
      code: (r['code'] as String?) ?? '',
      phone: (r['phone'] as String?) ?? '',
      percentBp: (r['percent'] as int?) ?? 0,
      note: (r['note'] as String?) ?? '',
      pinned: (r['pinned'] as int? ?? 0) == 1,
    );
  }

  /// The party of [accountId] (its own account or an accreditation's
  /// «علينا»); created on first use for accounts added from the chart, e.g.
  /// a customer.
  Future<Party?> ofAccount(int accountId) async {
    final byPayable = await _db.query(
      'acc_parties',
      where: 'payable_account_id = ?',
      whereArgs: [accountId],
    );
    if (byPayable.isNotEmpty) accountId = byPayable.first['account_id'] as int;
    final a = await ledger.account(accountId);
    if (a == null) return null;
    final kind = await _kindOf(a);
    if (kind == null) return null;
    var rows = await _db.query(
      'acc_parties',
      where: 'account_id = ?',
      whereArgs: [accountId],
    );
    if (rows.isEmpty) {
      await _db.insert('acc_parties', {
        'account_id': accountId,
        'kind': kind.name,
        'created_at': DateTime.now().toIso8601String(),
      });
      rows = await _db.query(
        'acc_parties',
        where: 'account_id = ?',
        whereArgs: [accountId],
      );
    }
    var p = await _row(rows.first, a);
    if (kind.separate && p.payable == null) {
      await _split(p);
      rows = await _db.query(
        'acc_parties',
        where: 'account_id = ?',
        whereArgs: [accountId],
      );
      p = await _row(rows.first, a);
    }
    return p.withBalances(
      await ledger.balanceOf(accountId),
      p.payable == null ? 0 : await ledger.balanceOf(p.payable!.id),
    );
  }

  Future<PartyKind?> _kindOf(Account a) async {
    final all = await ledger.accounts(archived: true);
    final byId = {for (final x in all) x.id: x};
    Account? cur = a;
    while (cur != null) {
      final k = PartyKindX.ofRole(cur.role);
      if (k != null) return k;
      cur = cur.parentId == null ? null : byId[cur.parentId];
    }
    return null;
  }

  /// Gives an accreditation its «علينا» account; a credit balance it had
  /// (from version 1.0.0, one netted account) moves there by one entry.
  Future<void> _split(Party p) async {
    final group = await ledger.byRole(Roles.accreditationsPayable);
    final pay = await ledger.addAccount(
      name: '${p.name} (علينا)',
      parentId: group.id,
    );
    await _db.update(
      'acc_parties',
      {'payable_account_id': pay.id},
      where: 'account_id = ?',
      whereArgs: [p.account.id],
    );
    final b = await ledger.balanceOf(p.account.id);
    if (b < 0) {
      await ledger.post(
        EntryDraft(
          date: Ledger.today(),
          memo: 'فصل «علينا» عن «لنا» — ${p.name}',
          kind: EntryKind.manual,
          ref: ref(p.account.id),
          lines: [
            JournalLine(accountId: p.account.id, debit: -b),
            JournalLine(accountId: pay.id, credit: -b),
          ],
        ),
      );
    }
  }

  /// Splits every accreditation that has one account (once, at start).
  Future<void> ensureSplit() async {
    final accounts = await ledger.childrenOfRole(
      Roles.accreditations,
      archived: true,
    );
    if (accounts.isEmpty) return;
    final rows = await _db.query(
      'acc_parties',
      columns: ['account_id', 'payable_account_id'],
    );
    final split = {
      for (final r in rows)
        if (r['payable_account_id'] != null) r['account_id'] as int,
    };
    for (final a in accounts) {
      if (!split.contains(a.id)) await ofAccount(a.id);
    }
  }

  /// Every party of [kind] with its balances (pinned first, then by name).
  Future<List<Party>> list(PartyKind kind, {bool archived = false}) async {
    final accounts = await ledger.childrenOfRole(
      kind.groupRole,
      archived: archived,
    );
    final rows = await _db.query('acc_parties');
    final byAccount = {for (final r in rows) r['account_id'] as int: r};
    final b = await ledger.balances();
    final out = <Party>[];
    for (final a in accounts) {
      final r = byAccount[a.id];
      final p =
          r == null ? Party(id: 0, kind: kind, account: a) : await _row(r, a);
      out.add(
        p.withBalances(
          b[a.id] ?? 0,
          p.payable == null ? 0 : (b[p.payable!.id] ?? 0),
        ),
      );
    }
    out.sort((x, y) {
      if (x.pinned != y.pinned) return x.pinned ? -1 : 1;
      return x.name.compareTo(y.name);
    });
    return out;
  }

  /// All parties of every kind (for «لنا / علينا» and payment due).
  Future<List<Party>> all() async => [
    for (final k in PartyKind.values) ...await list(k),
  ];

  /// A new party with an optional opening balance (signed: positive =
  /// «لنا»), posted against «أرصدة افتتاحية».
  Future<Party> add(
    PartyKind kind,
    String name, {
    String code = '',
    String phone = '',
    int percentBp = 0,
    String note = '',
    int opening = 0,
    String? date,
  }) async {
    final n = name.trim();
    if (n.isEmpty) throw LedgerException('اكتب الاسم');
    final existing = await list(kind, archived: true);
    if (existing.any((p) => p.name.trim() == n)) {
      throw LedgerException('يوجد ${kind.label} بهذا الاسم');
    }
    final group = await ledger.byRole(kind.groupRole);
    final account = await ledger.addAccount(
      name: n,
      parentId: group.id,
      note: note,
    );
    int? payId;
    if (kind.separate) {
      final payGroup = await ledger.byRole(Roles.accreditationsPayable);
      payId =
          (await ledger.addAccount(
            name: '$n (علينا)',
            parentId: payGroup.id,
          )).id;
    }
    await _db.insert('acc_parties', {
      'account_id': account.id,
      'kind': kind.name,
      'code': code.trim(),
      'phone': phone.trim(),
      'percent': percentBp,
      'note': note.trim(),
      'created_at': DateTime.now().toIso8601String(),
      'payable_account_id': payId,
    });
    if (opening != 0) {
      final eq = await ledger.byRole(Roles.opening);
      final target = opening > 0 ? account.id : (payId ?? account.id);
      await ledger.post(
        EntryDraft(
          date: date ?? Ledger.today(),
          memo: 'رصيد افتتاحي — $n',
          kind: EntryKind.opening,
          ref: ref(account.id),
          lines:
              opening > 0
                  ? [
                    JournalLine(accountId: target, debit: opening),
                    JournalLine(accountId: eq.id, credit: opening),
                  ]
                  : [
                    JournalLine(accountId: eq.id, debit: -opening),
                    JournalLine(accountId: target, credit: -opening),
                  ],
        ),
      );
    }
    return (await ofAccount(account.id))!;
  }

  Future<void> update(
    Party p, {
    String? name,
    String? code,
    String? phone,
    int? percentBp,
    String? note,
    bool? pinned,
  }) async {
    if (name != null && name.trim() != p.name) {
      await ledger.renameAccount(p.account.id, name);
      if (p.payable != null) {
        await ledger.renameAccount(p.payable!.id, '${name.trim()} (علينا)');
      }
    }
    await ofAccount(p.account.id);
    final values = {
      if (code != null) 'code': code.trim(),
      if (phone != null) 'phone': phone.trim(),
      if (percentBp != null) 'percent': percentBp,
      if (note != null) 'note': note.trim(),
      if (pinned != null) 'pinned': pinned ? 1 : 0,
    };
    // A rename alone changes only the accounts.
    if (values.isEmpty) return;
    await _db.update(
      'acc_parties',
      values,
      where: 'account_id = ?',
      whereArgs: [p.account.id],
    );
  }

  void _positive(int amount) {
    if (amount <= 0) throw LedgerException('اكتب مبلغًا أكبر من صفر');
  }

  Future<String> _name(int accountId) async =>
      (await ledger.account(accountId))?.name ?? '';

  Future<bool> _isFund(int accountId) async {
    final funds = await ledger.childrenOfRole(Roles.funds, archived: true);
    return funds.any((f) => f.id == accountId);
  }

  Future<void> _coverIfFund(int accountId, int amount) async {
    if (!await _isFund(accountId)) return;
    final bal = await ledger.balanceOf(accountId);
    if (bal < amount) {
      throw LedgerException(
        'رصيد «${await _name(accountId)}» ${formatCents(bal)} لا يكفي لـ ${formatCents(amount)}',
      );
    }
  }

  /// The party of an account, or null for a plain account (a fund, a
  /// revenue…).
  Future<Party?> _partyOf(int accountId) async {
    final rows = await _db.query(
      'acc_parties',
      columns: ['id'],
      where: 'account_id = ? OR payable_account_id = ?',
      whereArgs: [accountId, accountId],
    );
    if (rows.isEmpty) {
      // A party account without its row yet (added from the chart).
      final a = await ledger.account(accountId);
      if (a == null || await _kindOf(a) == null) return null;
    }
    return ofAccount(accountId);
  }

  /// How much of a credit of [base] to [p] settles its «لنا»: 0 for a
  /// party without separate balances or that owes us nothing; otherwise the
  /// user's choice (null = not chosen → refused).
  int _offset(Party? p, int base, int? offset) {
    if (p == null || !p.separate || p.toUs <= 0) return 0;
    if (offset == null) throw LedgerException(offsetRequired);
    final max = p.toUs < base ? p.toUs : base;
    if (offset < 0 || offset > max) {
      throw LedgerException('الخصم من دين لنا بين 0 و${formatCents(max)}');
    }
    return offset;
  }

  /// The credit lines of [amount] to the party of [accountId]: [offset]
  /// from «لنا», the rest to «علينا».
  List<JournalLine> _credit(
    Party? p,
    int accountId,
    int amount,
    int offset, {
    String memo = '',
  }) {
    if (p == null) {
      return [JournalLine(accountId: accountId, credit: amount, memo: memo)];
    }
    return [
      if (offset > 0)
        JournalLine(
          accountId: p.account.id,
          credit: offset,
          memo: 'خصم من دين لنا',
        ),
      if (amount - offset > 0)
        JournalLine(
          accountId: p.owedAccountId,
          credit: amount - offset,
          memo: memo,
        ),
    ];
  }

  /// The debit lines of [amount] to the party of [accountId]: what we owe
  /// it first, the rest becomes «لنا».
  List<JournalLine> _debit(Party? p, int accountId, int amount) {
    if (p == null || !p.separate) {
      return [
        JournalLine(accountId: p?.account.id ?? accountId, debit: amount),
      ];
    }
    final first = p.toThem < amount ? p.toThem : amount;
    return [
      if (first > 0) JournalLine(accountId: p.payable!.id, debit: first),
      if (amount - first > 0)
        JournalLine(
          accountId: p.account.id,
          debit: amount - first,
          memo: 'دين لنا',
        ),
    ];
  }

  /// «دين لنا»: the party owes us [amount]; [counterId] is what we gave or
  /// earned (a fund we paid from, a revenue, another party…).
  Future<JournalEntry> debtToUs(
    int partyId,
    int amount, {
    required int counterId,
    String memo = '',
    String? date,
  }) async {
    _positive(amount);
    final p = await _partyOf(partyId);
    final target = p?.account.id ?? partyId;
    if (target == counterId || p?.payable?.id == counterId) {
      throw LedgerException('اختر حسابًا مقابلًا غير الطرف نفسه');
    }
    await _coverIfFund(counterId, amount);
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo:
            memo.trim().isEmpty
                ? 'دين لنا على ${p?.name ?? await _name(partyId)}'
                : memo.trim(),
        kind: EntryKind.debtToUs,
        ref: ref(target),
        lines: [
          JournalLine(accountId: target, debit: amount),
          JournalLine(accountId: counterId, credit: amount),
        ],
      ),
    );
  }

  /// «دين علينا»: we owe the party; [counterId] is what we received (a fund
  /// they deposited in, an expense…). For an accreditation that owes us,
  /// [offset] of the amount settles that debt first; a [discountBp] keeps
  /// that share of the rest as our profit («أرباح خصم الديون») and we owe
  /// what remains.
  Future<JournalEntry> debtToThem(
    int partyId,
    int gross, {
    required int counterId,
    int discountBp = 0,
    int? offset,
    String memo = '',
    String? date,
  }) async {
    _positive(gross);
    final p = await _partyOf(partyId);
    if ((p?.account.id ?? partyId) == counterId ||
        p?.payable?.id == counterId) {
      throw LedgerException('اختر حسابًا مقابلًا غير الطرف نفسه');
    }
    if (discountBp < 0 || discountBp > 10000) {
      throw LedgerException('نسبة الخصم بين 0 و100');
    }
    final s = _offset(p, gross, offset);
    final rest = gross - s;
    final discount = percentOf(rest, discountBp);
    final net = rest - discount;
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo:
            memo.trim().isEmpty
                ? 'دين علينا لـ ${p?.name ?? await _name(partyId)}'
                : memo.trim(),
        kind: EntryKind.debtToThem,
        ref: ref(p?.account.id ?? partyId),
        meta: {
          'gross': gross,
          if (s > 0) 'offset': s,
          if (discount > 0) 'discountBp': discountBp,
          if (discount > 0) 'discount': discount,
        },
        lines: [
          JournalLine(accountId: counterId, debit: gross),
          ..._credit(p, partyId, s + net, s),
          if (discount > 0)
            JournalLine(
              accountId: (await ledger.byRole(Roles.revPayableDiscount)).id,
              credit: discount,
              memo: 'خصم ${formatPercent(discountBp)}٪',
            ),
        ],
      ),
    );
  }

  /// Money from the party into a fund («قبض»، or «مرتجع» with
  /// [returned]). For an accreditation that owes us, [offset] of it pays
  /// that debt and the rest is a deposit we owe.
  Future<JournalEntry> receive(
    int partyId,
    int amount, {
    required int fundId,
    int? offset,
    String memo = '',
    String? date,
    bool returned = false,
    double? rate,
  }) async {
    _positive(amount);
    final p = await _partyOf(partyId);
    // For a fund in another currency [amount] is in that currency.
    final side = await books.fundSide(fundId, amount, inflow: true, rate: rate);
    final s = _offset(p, side.base, offset);
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo:
            memo.trim().isEmpty
                ? '${returned ? 'مرتجع من' : 'قبض من'} ${p?.name ?? await _name(partyId)}'
                : memo.trim(),
        kind: returned ? EntryKind.returned : EntryKind.receipt,
        ref: ref(p?.account.id ?? partyId),
        meta: {
          if (s > 0) 'offset': s,
          if (side.fx != null) 'fx': side.fx,
          if (side.fx != null) 'rate': rate,
        },
        lines: [
          JournalLine(accountId: fundId, debit: side.base, fxAmount: side.fx),
          ..._credit(p, partyId, side.base, s),
        ],
      ),
    );
  }

  /// Money from a fund to the party («دفع» / «صرف»): it settles what we
  /// owe the party first; any excess is a debt to us.
  Future<JournalEntry> pay(
    int partyId,
    int amount, {
    required int fundId,
    String memo = '',
    String? date,
  }) async {
    _positive(amount);
    // Checks the fund covers it; for a fund in another currency [amount] is
    // in that currency, at its average cost.
    final side = await books.fundSide(fundId, amount, inflow: false);
    final p = await _partyOf(partyId);
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo:
            memo.trim().isEmpty
                ? 'دفع إلى ${p?.name ?? await _name(partyId)}'
                : memo.trim(),
        kind: EntryKind.payment,
        ref: ref(p?.account.id ?? partyId),
        meta: side.fx == null ? null : {'fx': side.fx},
        lines: [
          ..._debit(p, partyId, side.base),
          JournalLine(accountId: fundId, credit: side.base, fxAmount: side.fx),
        ],
      ),
    );
  }

  /// From one party's account to another (an accreditation's money handed
  /// to a transfer company…): the first owes us less (with [offset] for an
  /// accreditation that owes us), the second more.
  Future<JournalEntry> transfer(
    int fromId,
    int toId,
    int amount, {
    int? offset,
    String memo = '',
    String? date,
  }) async {
    _positive(amount);
    final from = await _partyOf(fromId);
    final to = await _partyOf(toId);
    if ((from?.account.id ?? fromId) == (to?.account.id ?? toId)) {
      throw LedgerException('اختر طرفين مختلفين');
    }
    final s = _offset(from, amount, offset);
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo:
            memo.trim().isEmpty
                ? 'تحويل من ${from?.name ?? await _name(fromId)} إلى ${to?.name ?? await _name(toId)}'
                : memo.trim(),
        kind: EntryKind.partyTransfer,
        ref: ref(from?.account.id ?? fromId),
        meta: {'to': to?.account.id ?? toId, if (s > 0) 'offset': s},
        lines: [
          ..._debit(to, toId, amount),
          ..._credit(from, fromId, amount, s),
        ],
      ),
    );
  }

  /// An accreditation's salary handed to us with our brokerage: the fund
  /// gets the whole [gross], our share is revenue («عمولات وساطة
  /// المعتمدين») and we owe them the rest ([offset] of it settles what they
  /// owe us). (The web ERP owed them the whole amount and booked the
  /// brokerage as profit too.)
  Future<JournalEntry> salaryWithBrokerage(
    int partyId,
    int gross, {
    required int fundId,
    int brokerageBp = 0,
    int? offset,
    String memo = '',
    String? date,
  }) async {
    _positive(gross);
    if (brokerageBp < 0 || brokerageBp > 10000) {
      throw LedgerException('نسبة الوساطة بين 0 و100');
    }
    final brokerage = percentOf(gross, brokerageBp);
    final rest = gross - brokerage;
    final p = await _partyOf(partyId);
    final s = _offset(p, rest, offset);
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo:
            memo.trim().isEmpty
                ? 'راتب من ${p?.name ?? await _name(partyId)}'
                : memo.trim(),
        kind: EntryKind.brokerage,
        ref: ref(p?.account.id ?? partyId),
        meta: {
          'gross': gross,
          'brokerageBp': brokerageBp,
          'brokerage': brokerage,
          if (s > 0) 'offset': s,
        },
        lines: [
          JournalLine(accountId: fundId, debit: gross),
          ..._credit(p, partyId, rest, s),
          if (brokerage > 0)
            JournalLine(
              accountId: (await ledger.byRole(Roles.revAccBrokerage)).id,
              credit: brokerage,
              memo: 'وساطة ${formatPercent(brokerageBp)}٪',
            ),
        ],
      ),
    );
  }

  /// «تسوية»: settles [amount] of an accreditation's «لنا» against its
  /// «علينا» (no cash moves), as the web ERP's settlement panel.
  Future<JournalEntry> settleBuckets(
    int partyId,
    int amount, {
    String memo = '',
    String? date,
  }) async {
    _positive(amount);
    final p = await _partyOf(partyId);
    if (p == null || !p.separate) {
      throw LedgerException('التسوية للمعتمدين فقط');
    }
    final max = p.toUs < p.toThem ? p.toUs : p.toThem;
    if (max <= 0) {
      throw LedgerException('لا يوجد دين لنا ودين علينا معًا للتسوية');
    }
    if (amount > max) {
      throw LedgerException('الحد الأقصى للتسوية ${formatCents(max)}');
    }
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo:
            memo.trim().isEmpty
                ? 'تسوية دين لنا مع دين علينا — ${p.name}'
                : memo.trim(),
        kind: EntryKind.settlement,
        ref: ref(p.account.id),
        meta: {'settled': amount},
        lines: [
          JournalLine(
            accountId: p.payable!.id,
            debit: amount,
            memo: 'من علينا',
          ),
          JournalLine(accountId: p.account.id, credit: amount, memo: 'من لنا'),
        ],
      ),
    );
  }

  /// A sub-agency's share of a cycle: [base] (column W of its sheet) comes
  /// from [counterId]; the company keeps [companyBp] of it as revenue
  /// («أرباح الوكالات الفرعية») and we owe the agency the rest.
  Future<JournalEntry> cycleShare(
    int partyId,
    int base, {
    required int counterId,
    required int companyBp,
    String cycle = '',
    String memo = '',
    String? date,
  }) async {
    _positive(base);
    if (partyId == counterId) {
      throw LedgerException('اختر حسابًا مقابلًا غير الوكالة');
    }
    if (companyBp < 0 || companyBp > 10000) {
      throw LedgerException('نسبة الشركة بين 0 و100');
    }
    final company = percentOf(base, companyBp);
    final agency = base - company;
    final name = await _name(partyId);
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo:
            memo.trim().isEmpty
                ? 'أرباح ${cycle.isEmpty ? 'دورة' : cycle} — $name'
                : memo.trim(),
        kind: EntryKind.share,
        ref: ref(partyId),
        meta: {
          'base': base,
          'companyBp': companyBp,
          'company': company,
          'agency': agency,
          'cycle': cycle,
        },
        lines: [
          JournalLine(accountId: counterId, debit: base),
          if (agency > 0)
            JournalLine(
              accountId: partyId,
              credit: agency,
              memo: 'حصة الوكالة',
            ),
          if (company > 0)
            JournalLine(
              accountId: (await ledger.byRole(Roles.revSubAgency)).id,
              credit: company,
              memo: 'حصة الشركة ${formatPercent(companyBp)}٪',
            ),
        ],
      ),
    );
  }

  /// A reward to a party (an expense we owe them); paid now from [fundId]
  /// or left in their account. (The web ERP paid it from the fund and
  /// still added it to the agency's balance.)
  Future<JournalEntry> reward(
    int partyId,
    int amount, {
    int? fundId,
    String memo = '',
    String? date,
  }) async {
    _positive(amount);
    if (fundId != null) await _coverIfFund(fundId, amount);
    final party = await ofAccount(partyId);
    final expRole =
        party?.kind == PartyKind.member
            ? Roles.expMemberRewards
            : Roles.expSubAgency;
    final exp = await ledger.byRole(expRole);
    final name = party?.name ?? '';
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo: memo.trim().isEmpty ? 'مكافأة $name' : memo.trim(),
        kind: EntryKind.reward,
        ref: ref(partyId),
        lines: [
          JournalLine(accountId: exp.id, debit: amount),
          JournalLine(accountId: partyId, credit: amount),
          if (fundId != null) ...[
            JournalLine(
              accountId: partyId,
              debit: amount,
              memo: 'دُفعت من الصندوق',
            ),
            JournalLine(accountId: fundId, credit: amount),
          ],
        ],
      ),
    );
  }

  /// «مطلوب دفع»: the accreditations and sub-agencies we owe.
  Future<List<Party>> paymentDue() async => [
    for (final k in [PartyKind.accreditation, PartyKind.subAgency])
      for (final p in await list(k))
        if (p.toThem > 0) p,
  ];

  /// «تسليم المحدد»: pays every chosen party what we owe it, from one fund,
  /// in one entry. (The web ERP zeroed these debts without paying them.)
  Future<JournalEntry> settle(
    Map<int, int> amounts, {
    required int fundId,
    String? date,
    String memo = '',
  }) async {
    final lines = <JournalLine>[];
    var total = 0;
    for (final e in amounts.entries) {
      if (e.value <= 0) continue;
      total += e.value;
      final p = await _partyOf(e.key);
      lines.add(
        JournalLine(
          accountId: p?.owedAccountId ?? e.key,
          debit: e.value,
          memo: p?.name ?? await _name(e.key),
        ),
      );
    }
    if (lines.isEmpty) throw LedgerException('اختر طرفًا واحدًا على الأقل');
    await _coverIfFund(fundId, total);
    lines.add(JournalLine(accountId: fundId, credit: total));
    return ledger.post(
      EntryDraft(
        date: date ?? Ledger.today(),
        memo:
            memo.trim().isEmpty
                ? 'تسليم مطلوب الدفع (${lines.length - 1})'
                : memo.trim(),
        kind: EntryKind.settlement,
        meta: {'parties': amounts.keys.toList()},
        lines: lines,
      ),
    );
  }

  /// Bulk opening balances (pasted «الاسم المبلغ» lines): creates the
  /// missing parties and posts one opening entry. [toUs] tells whether the
  /// amounts are owed to us or by us.
  Future<({int created, int lines, JournalEntry? entry})> importBalances(
    PartyKind kind,
    List<(String name, int amount)> rows, {
    required bool toUs,
    String? date,
  }) => importRows(
    kind,
    [for (final (name, amount) in rows) ImportRow('', name, amount)],
    toUs: toUs,
    date: date,
  );

  /// Bulk opening balances from rows of «الكود، الاسم، المبلغ» (a file, a
  /// Google sheet or pasted lines, the web ERP's `bulk-balance`): a party
  /// is found by its code, else by its name, else created with both.
  Future<({int created, int lines, JournalEntry? entry})> importRows(
    PartyKind kind,
    List<ImportRow> rows, {
    required bool toUs,
    String? date,
  }) async {
    final all = await list(kind, archived: true);
    final byName = {for (final p in all) p.name.trim(): p};
    final byCode = {
      for (final p in all)
        if (p.code.trim().isNotEmpty) p.code.trim(): p,
    };
    var created = 0;
    final amounts = <int, int>{};
    for (final r in rows) {
      if (!r.valid) continue;
      final code = r.code.trim();
      final n = r.name.trim().isEmpty ? code : r.name.trim();
      var p = (code.isEmpty ? null : byCode[code]) ?? byName[n];
      if (p == null) {
        p = await add(kind, n, code: code);
        byName[n] = p;
        if (code.isNotEmpty) byCode[code] = p;
        created++;
      }
      final id = toUs ? p.account.id : p.owedAccountId;
      amounts[id] = (amounts[id] ?? 0) + (toUs ? r.amount : -r.amount);
    }
    if (amounts.isEmpty) return (created: created, lines: 0, entry: null);
    final entry = await books.openingBalances(amounts, date: date);
    return (created: created, lines: amounts.length, entry: entry);
  }

  /// The rows of a sheet or a file: A code, B name, C amount (the web
  /// ERP's columns, header row first), or just «الاسم، المبلغ». A first
  /// row without an amount is the header.
  static List<ImportRow> parseTable(List<List<String>> rows) {
    final out = <ImportRow>[];
    for (var i = 0; i < rows.length; i++) {
      final cells = [for (final c in rows[i]) c.trim()];
      while (cells.isNotEmpty && cells.last.isEmpty) {
        cells.removeLast();
      }
      if (cells.isEmpty) continue;
      ImportRow row;
      if (cells.length >= 3) {
        row = ImportRow.parse(cells[0], cells[1], cells[2], line: i + 1);
      } else if (cells.length == 2) {
        row = ImportRow.parse('', cells[0], cells[1], line: i + 1);
      } else {
        row = ImportRow('', cells[0], 0, line: i + 1, error: 'لا مبلغ');
      }
      // The header: the first row whose amount is not a number.
      if (i == 0 && out.isEmpty && !row.valid) continue;
      out.add(row);
    }
    return out;
  }

  /// Pasted lines: «الاسم المبلغ», or «الكود الاسم المبلغ» when the cells
  /// are separated by tabs (copied from Excel / Google Sheets).
  static List<ImportRow> parsePasted(String text) {
    final lines = text.split(RegExp(r'\r?\n'));
    if (lines.any((l) => '\t'.allMatches(l).length >= 2)) {
      return parseTable([for (final l in lines) l.split('\t')]);
    }
    return [
      for (final (name, amount) in parseLines(text))
        ImportRow('', name, amount),
    ];
  }

  /// «الاسم المبلغ» per line (tab, comma or spaces before the amount).
  static List<(String, int)> parseLines(String text) {
    final out = <(String, int)>[];
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final m = RegExp(
        r'^(.*?)[\s,\t؛;:]+([-−]?[\d٠-٩۰-۹.,٫٬]+)\s*$',
      ).firstMatch(line);
      if (m == null) continue;
      final amount = parseCents(m.group(2)!.replaceAll('−', '-'));
      if (amount == null) continue;
      out.add((m.group(1)!.trim(), amount.abs()));
    }
    return out;
  }
}

/// One row of a bulk balance import.
class ImportRow {
  const ImportRow(this.code, this.name, this.amount, {this.line, this.error});

  /// [amount] as typed in the sheet («1,200.50», «١٢٠٠»).
  factory ImportRow.parse(
    String code,
    String name,
    String amount, {
    int? line,
  }) {
    final a = parseCents(amount.replaceAll('−', '-'));
    final err =
        code.trim().isEmpty && name.trim().isEmpty
            ? 'الكود أو الاسم مطلوب'
            : (a == null || a <= 0 ? 'مبلغ غير صالح' : null);
    return ImportRow(code, name, a ?? 0, line: line, error: err);
  }

  final String code;
  final String name;
  final int amount;

  /// The row in the sheet (1-based), for the preview.
  final int? line;
  final String? error;
  bool get valid => error == null && amount > 0;
}
