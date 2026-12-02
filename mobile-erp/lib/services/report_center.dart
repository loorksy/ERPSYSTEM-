import '../accounting/books.dart';
import '../accounting/chart.dart';
import '../accounting/currencies.dart';
import '../accounting/cycle_posting.dart';
import '../accounting/deferred.dart';
import '../accounting/ledger.dart';
import '../accounting/money.dart';
import '../accounting/parties.dart';
import '../accounting/reports.dart';
import '../accounting/tafqeet.dart';
import '../accounting/trading.dart';
import '../data/app_database.dart';
import 'report_doc.dart';
import 'report_docs.dart';

/// «مركز التقارير» (1.1): the web ERP's report suite as [ReportDoc]s —
/// lists, movements, reconciliation, the comprehensive report, the unified
/// cycle report and the voucher — all read from the books.
class ReportCenter {
  ReportCenter({
    required this.ledger,
    required this.books,
    required this.reports,
    required this.parties,
    required this.trading,
    required this.deferred,
    required this.posting,
    required this.db,
  });
  final Ledger ledger;
  final Books books;
  final Reports reports;
  final Parties parties;
  final Trading trading;
  final Deferred deferred;
  final CyclePosting posting;
  final AppDatabase db;

  static String _m(int c) => c == 0 ? '—' : formatCents(c);
  static String _d(String? iso) => ReportDocs.d(iso);

  static String _period(String? from, String? to) =>
      from == null && to == null
          ? 'كل الفترات'
          : from == null
          ? 'حتى ${_d(to)}'
          : 'من ${_d(from)} إلى ${_d(to ?? Ledger.today())}';

  // ---------------------------------------------------------------- lists

  /// «كل المعتمدين» / «شركات التحويل» / «الوكالات الفرعية»…
  Future<ReportDoc> partyList(PartyKind kind, String workspace) async {
    final list = await parties.list(kind);
    final toUs = list.fold(0, (n, p) => n + p.toUs);
    final toThem = list.fold(0, (n, p) => n + p.toThem);
    final agency = kind == PartyKind.subAgency;
    return ReportDoc(
      title: kind.plural,
      subtitle: '$workspace · ${_d(Ledger.today())} · ${list.length}',
      summary: [
        ('لنا', formatCents(toUs)),
        ('علينا', formatCents(toThem)),
        ('الصافي', formatCents(toUs - toThem)),
      ],
      tables: [
        PdfTable(
          headers: [
            'الاسم',
            'الكود',
            if (agency) 'نسبة الشركة',
            'لنا',
            'علينا',
          ],
          widths: agency ? const [3, 1, 1, 1.4, 1.4] : const [3.2, 1, 1.5, 1.5],
          rows: [
            for (final p in list)
              [
                p.name,
                p.code,
                if (agency) '${formatPercent(p.percentBp)}٪',
                _m(p.toUs),
                _m(p.toThem),
              ],
          ],
          total: [
            'المجموع',
            '',
            if (agency) '',
            formatCents(toUs),
            formatCents(toThem),
          ],
        ),
      ],
    );
  }

  /// «كل الصناديق»: details, currency and balances.
  Future<ReportDoc> fundsList(String workspace) async {
    final funds = await books.fundInfos();
    final base = await ledger.baseCurrency();
    final total = funds.fold(0, (n, f) => n + f.balance);
    return ReportDoc(
      title: 'الصناديق',
      subtitle: '$workspace · ${_d(Ledger.today())}',
      summary: [
        ('إجمالي النقدية ($base)', formatCents(total)),
        ('عدد الصناديق', '${funds.length}'),
      ],
      tables: [
        PdfTable(
          headers: const [
            'الصندوق',
            'الرقم',
            'الدولة / المنطقة',
            'العملة',
            'الرصيد بعملته',
            'القيمة',
          ],
          widths: const [2.4, 1, 1.6, 0.9, 1.5, 1.4],
          rows: [
            for (final f in funds)
              [
                '${f.account.name}${f.main ? ' (الرئيسي)' : ''}',
                f.number,
                [f.country, f.region].where((x) => x.isNotEmpty).join(' / '),
                f.foreign ? f.currency : base,
                formatCents(f.foreign ? f.fxBalance : f.balance),
                formatCents(f.balance),
              ],
          ],
          total: ['المجموع', '', '', '', '', formatCents(total)],
        ),
      ],
    );
  }

  /// «الحركات»: every entry of a period.
  Future<ReportDoc> movements(
    String workspace, {
    String? from,
    String? to,
  }) async {
    final list = await ledger.entries(from: from, to: to, limit: 100000);
    final live = list.where((e) => !e.reversed && !e.isReversal);
    return ReportDoc(
      title: 'سجل الحركات',
      subtitle: '$workspace · ${_period(from, to)}',
      summary: [
        ('عدد القيود', '${list.length}'),
        ('القيود السارية', '${live.length}'),
        ('مجموعها', formatCents(live.fold(0, (n, e) => n + e.total))),
      ],
      tables: [
        PdfTable(
          headers: const ['البيان', 'النوع', 'التاريخ', 'رقم', 'المبلغ'],
          widths: const [3.2, 1.3, 1.4, 0.7, 1.3],
          rows: [
            for (final e in list.reversed)
              [
                '${e.memo}${e.reversed ? ' (مُلغى)' : ''}',
                EntryKind.label(e.kind),
                _d(e.date),
                '${e.number}',
                formatCents(e.total),
              ],
          ],
        ),
      ],
    );
  }

  /// «مصادر الربح» of a period.
  Future<ReportDoc> profitSources(
    String workspace, {
    String? from,
    String? to,
  }) async {
    final inc = await reports.incomeStatement(from: from, to: to);
    final leaves = <AccountNode>[];
    void walk(AccountNode n) {
      if (n.children.isEmpty && !n.account.isGroup) {
        if (n.balance != 0) leaves.add(n);
      } else {
        n.children.forEach(walk);
      }
    }

    walk(inc.revenue);
    leaves.sort((a, b) => b.balance.compareTo(a.balance));
    final total = inc.revenue.balance;
    return ReportDoc(
      title: 'مصادر الربح',
      subtitle: '$workspace · ${_period(from, to)}',
      summary: [
        ('الإيرادات', formatCents(total)),
        ('المصاريف', formatCents(inc.expenses.balance)),
        ('صافي الربح', formatCents(inc.net)),
      ],
      tables: [
        PdfTable(
          headers: const ['المصدر', 'النسبة', 'المبلغ'],
          widths: const [3.4, 1, 1.6],
          rows: [
            for (final n in leaves)
              [
                n.account.name,
                total == 0
                    ? ''
                    : '${(n.balance * 100 / total).toStringAsFixed(0)}٪',
                formatCents(n.balance),
              ],
          ],
          total: ['المجموع', '', formatCents(total)],
        ),
        PdfTable(
          title: 'المصاريف',
          headers: const ['البند', 'المبلغ'],
          rows: ReportDocs.nodeRows(inc.expenses),
          total: ['إجمالي المصاريف', formatCents(inc.expenses.balance)],
        ),
      ],
    );
  }

  /// «المطابقة»: the web ERP's settlement summary (cash, what we owe and
  /// are owed, deferred, profits by source, expenses), read from the books,
  /// with the books' own checks.
  Future<ReportDoc> reconciliation(String workspace) async {
    final d = await reports.dashboard();
    final inc = await reports.incomeStatement();
    final tb = await reports.trialBalance();
    final bs = await reports.balanceSheet();
    final deferredTotal = await deferred.total();
    final held = await deferred.held();
    final people = {for (final l in await deferred.lines()) l.memberId}.length;
    final b = await ledger.balances();
    Future<int> rev(String role) async {
      final a = await ledger.byRole(role);
      return -(b[a.id] ?? 0);
    }

    final cogs = b[(await ledger.byRole(Roles.cogs)).id] ?? 0;
    final sources = [
      ('أرباح خصم التحويل', await rev(Roles.revTransferDiscount)),
      ('وساطة المعتمدين', await rev(Roles.revAccBrokerage)),
      ('أرباح التدقيق (Y+Z)', await rev(Roles.revAudit)),
      ('حصة الشركة من الوكالات', await rev(Roles.revSubAgency)),
      ('فرق التصريف', await rev(Roles.revFx)),
      ('ربح الشحن (المبيعات − التكلفة)', await rev(Roles.revShipping) - cogs),
    ];
    final profits = sources.fold(0, (n, x) => n + x.$2);
    final netResult = profits - inc.expenses.balance - d.payables;
    final stock = await trading.items();
    final stockOk = stock.every((i) => i.qty >= 0 && i.value >= 0);
    return ReportDoc(
      title: 'تقرير المطابقة',
      subtitle: '$workspace · ${_d(Ledger.today())}',
      summary: [
        ('النقدية', formatCents(d.cash)),
        ('لنا', formatCents(d.receivables)),
        ('علينا', formatCents(d.payables)),
        ('المؤجل', formatCents(deferredTotal)),
      ],
      tables: [
        PdfTable(
          title: 'الأرصدة',
          headers: const ['البند', 'المبلغ'],
          rows: [
            ['النقدية في الصناديق', formatCents(d.cash)],
            ['دين علينا (كل الأطراف)', formatCents(d.payables)],
            ['دين لنا (كل الأطراف)', formatCents(d.receivables)],
            ['مطلوب دفع (المعتمدون والوكالات)', formatCents(d.paymentDue)],
            [
              'رصيد المؤجل ($people عضو) — وديعة لم تُسلَّم',
              formatCents(deferredTotal),
            ],
            ['قيمة المخزون', formatCents(d.stockValue)],
            ['إجمالي المصاريف', formatCents(inc.expenses.balance)],
          ],
        ),
        PdfTable(
          title: 'الأرباح حسب المصدر',
          headers: const ['المصدر', 'المبلغ'],
          rows: [
            for (final (l, v) in sources) [l, formatCents(v)],
          ],
          total: ['مجموع الأرباح', formatCents(profits)],
        ),
        PdfTable(
          title: 'التسوية',
          headers: const ['البند', 'المبلغ'],
          rows: [
            ['مجموع الأرباح', formatCents(profits)],
            ['ناقص المصاريف', formatCents(inc.expenses.balance)],
            ['ناقص ما علينا', formatCents(d.payables)],
          ],
          total: [netResult < 0 ? 'عجز' : 'فائض', formatCents(netResult.abs())],
        ),
        PdfTable(
          title: 'فحوص الدفاتر',
          headers: const ['الفحص', 'النتيجة'],
          rows: [
            [
              'ميزان المراجعة متوازن',
              tb.balanced
                  ? 'نعم ✓'
                  : 'لا ✗ (${formatCents(tb.debit - tb.credit)})',
            ],
            ['الميزانية متوازنة', bs.balanced ? 'نعم ✓' : 'لا ✗'],
            [
              'حساب «رواتب الأعضاء المؤجلة» يساوي المؤجل',
              held == deferredTotal
                  ? 'نعم ✓'
                  : 'الفرق ${formatCents(deferredTotal - held)} (اختر المعتمد الرئيسي)',
            ],
            ['كميات وقيم المخزون غير سالبة', stockOk ? 'نعم ✓' : 'لا ✗'],
          ],
        ),
      ],
      note:
          '«الفائض / العجز» كما في الويب: الأرباح ناقص المصاريف ناقص ما علينا. الأرقام كلها من دفتر القيود.',
    );
  }

  /// «التقرير الشامل»: the summary, every fund and party list, the income
  /// statement and the latest movements.
  Future<ReportDoc> comprehensive(String workspace) async {
    final d = await reports.dashboard();
    final inc = await reports.incomeStatement();
    final funds = await fundsList(workspace);
    final tables = <PdfTable>[
      PdfTable(
        title: 'الملخص',
        headers: const ['البند', 'المبلغ'],
        rows: [
          ['النقدية', formatCents(d.cash)],
          ['لنا عند الآخرين', formatCents(d.receivables)],
          ['علينا للآخرين', formatCents(d.payables)],
          ['مطلوب دفع', formatCents(d.paymentDue)],
          ['رصيد المؤجل', formatCents(d.deferred)],
          ['قيمة المخزون', formatCents(d.stockValue)],
          ['الإيرادات (كل الفترات)', formatCents(inc.revenue.balance)],
          ['المصاريف (كل الفترات)', formatCents(inc.expenses.balance)],
          ['صافي الربح', formatCents(inc.net)],
        ],
      ),
      for (final t in funds.tables)
        PdfTable(
          title: 'الصناديق',
          headers: t.headers,
          rows: t.rows,
          total: t.total,
          widths: t.widths,
        ),
    ];
    for (final k in [
      PartyKind.accreditation,
      PartyKind.transferCompany,
      PartyKind.subAgency,
      PartyKind.carrier,
      PartyKind.member,
    ]) {
      final doc = await partyList(k, workspace);
      final t = doc.tables.first;
      if (t.rows.isEmpty) continue;
      tables.add(
        PdfTable(
          title: k.plural,
          headers: t.headers,
          rows: t.rows,
          total: t.total,
          widths: t.widths,
        ),
      );
    }
    final recent = await ledger.entries(limit: 50);
    tables.add(
      PdfTable(
        title: 'آخر الحركات',
        headers: const ['البيان', 'النوع', 'التاريخ', 'رقم', 'المبلغ'],
        widths: const [3.2, 1.3, 1.4, 0.7, 1.3],
        rows: [
          for (final e in recent)
            [
              '${e.memo}${e.reversed ? ' (مُلغى)' : ''}',
              EntryKind.label(e.kind),
              _d(e.date),
              '${e.number}',
              formatCents(e.total),
            ],
        ],
      ),
    );
    return ReportDoc(
      title: 'التقرير الشامل',
      subtitle: '$workspace · ${_d(Ledger.today())}',
      summary: [
        ('النقدية', formatCents(d.cash)),
        ('لنا', formatCents(d.receivables)),
        ('علينا', formatCents(d.payables)),
        ('صافي الربح', formatCents(inc.net)),
      ],
      tables: tables,
    );
  }

  /// «تقرير الدورة الموحّد»: a cycle's figures, its posted entries, the
  /// sub-agencies' shares and its deferred salaries.
  Future<ReportDoc> cycleUnified(int cycleId, String workspace) async {
    final f = await posting.figures(cycleId);
    final profit = await reports.cycleProfit(cycleId);
    final def = await deferred.lines(cycleId: cycleId);
    final rows = await ledger.db.query(
      'acc_entries',
      columns: ['id'],
      where: 'ref LIKE ?',
      whereArgs: ['cycle:$cycleId:%'],
      orderBy: 'number',
    );
    final entries = [
      for (final r in rows) (await ledger.entry(r['id'] as int))!,
    ];
    final accounts = {
      for (final a in await ledger.accounts(archived: true)) a.id: a,
    };
    final live = entries.where((e) => !e.reversed && !e.isReversal).toList();
    return ReportDoc(
      title: 'تقرير الدورة: ${f.name}',
      subtitle: '$workspace · ${_d(Ledger.today())}',
      summary: [
        ('رواتب الوكيل', formatCents(f.agentSalaries)),
        ('خصم التحويل', formatCents(f.discount)),
        ('جدول الإدارة W', formatCents(f.mgmtW)),
        ('ربح الدورة', formatCents(profit)),
      ],
      tables: [
        PdfTable(
          title: 'أرقام الجداول',
          headers: const ['البند', 'المبلغ'],
          rows: [
            ['رواتب جدول الوكيل (قبل الخصم)', formatCents(f.agentSalaries)],
            [
              'خصم التحويل ${f.cycle.transferDiscountPct.toString().replaceAll(RegExp(r'\.0$'), '')}٪',
              formatCents(f.discount),
            ],
            ['الرواتب بعد الخصم', formatCents(f.agentNet)],
            ['عمود W (الإدارة)', formatCents(f.mgmtW)],
            ['Y + Z (أرباح التدقيق)', formatCents(f.mgmtYZ)],
            ['ربح الدورة المرحّل', formatCents(profit)],
            [
              'رواتب مؤجلة (${def.length})',
              formatCents(def.fold(0, (n, l) => n + l.amount)),
            ],
          ],
        ),
        PdfTable(
          title: 'قيود الدورة السارية',
          headers: const ['القيد', 'الحساب', 'مدين', 'دائن'],
          widths: const [2.4, 2.4, 1.2, 1.2],
          rows: [
            for (final e in live)
              for (final l in e.lines)
                [
                  '#${e.number} ${e.memo}',
                  accounts[l.accountId]?.name ?? '—',
                  _m(l.debit),
                  _m(l.credit),
                ],
          ],
        ),
        if (def.isNotEmpty)
          PdfTable(
            title: 'الرواتب المؤجلة',
            headers: const ['رقم المستخدم', 'قبل الخصم', 'مؤجل'],
            rows: [
              for (final l in def)
                [
                  l.memberId,
                  formatCents(l.salaryBefore),
                  formatCents(l.amount),
                ],
            ],
            total: [
              'المجموع',
              '',
              formatCents(def.fold(0, (n, l) => n + l.amount)),
            ],
          ),
      ],
      note:
          entries.length == live.length
              ? null
              : 'أُعيد ترحيل بعض الأجزاء: القيود الملغاة لا تظهر هنا (تبقى في دفتر القيود).',
    );
  }

  /// A voucher of one entry, with the amount in words and signatures.
  Future<ReportDoc> voucher(int entryId, String workspace) async {
    final e = await ledger.entry(entryId);
    if (e == null) throw LedgerException('القيد غير موجود');
    final accounts = {
      for (final a in await ledger.accounts(archived: true)) a.id: a,
    };
    final base = await ledger.baseCurrency();
    final foreign = await ledger.foreignFunds();
    final title = switch (e.kind) {
      EntryKind.receipt || EntryKind.returned => 'سند قبض',
      EntryKind.payment || EntryKind.expense => 'سند صرف',
      EntryKind.transfer => 'سند تحويل',
      _ => 'سند قيد',
    };
    final fx = [
      for (final l in e.lines)
        if (l.fxAmount != null &&
            l.fxAmount! > 0 &&
            foreign[l.accountId] != null)
          '${formatCents(l.fxAmount!)} ${foreign[l.accountId]} (${accounts[l.accountId]?.name})',
    ];
    return ReportDoc(
      title: '$title رقم ${e.number}',
      subtitle: '$workspace · ${_d(e.date)}${e.reversed ? ' · مُلغى' : ''}',
      summary: [
        ('المبلغ', formatCents(e.total)),
        ('التاريخ', _d(e.date)),
        ('النوع', EntryKind.label(e.kind)),
      ],
      words: amountInWords(
        e.total,
        currency: currencyName(base),
        subunit: currencyInfo(base)?.subunit,
      ),
      tables: [
        PdfTable(
          title: e.memo,
          headers: const ['الحساب', 'البيان', 'مدين', 'دائن'],
          widths: const [2.6, 2.2, 1.2, 1.2],
          rows: [
            for (final l in e.lines)
              [
                accounts[l.accountId]?.name ?? '—',
                l.memo,
                _m(l.debit),
                _m(l.credit),
              ],
          ],
          total: ['المجموع', '', formatCents(e.total), formatCents(e.total)],
        ),
      ],
      note: fx.isEmpty ? null : 'بعملة الصندوق: ${fx.join('، ')}',
      signatures: switch (e.kind) {
        EntryKind.receipt ||
        EntryKind.returned => const ['المسلِّم', 'المستلم', 'المحاسب'],
        EntryKind.payment ||
        EntryKind.expense => const ['المستلم', 'المحاسب', 'المدير'],
        _ => const ['المحاسب', 'المدير'],
      },
    );
  }
}
