// Flutter 3.50 deprecates its bundled Material exports; keep the SDK widgets.
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';

import '../../accounting/books.dart';
import '../../accounting/chart.dart';
import '../../accounting/currencies.dart';
import '../../accounting/cycle_posting.dart';
import '../../accounting/ledger.dart';
import '../../accounting/money.dart';
import '../../accounting/parties.dart';
import '../../app_services.dart';
import '../../services/report_docs.dart';
import '../../data/file_import.dart';
import '../../google/sheets_client.dart';
import '../spreadsheet_link.dart';
import '../erp_theme.dart';
import '../erp_widgets.dart';
import '../help.dart';
import '../ui_kit.dart';
import 'books_kit.dart';
import 'accounts_page.dart';
import 'funds_page.dart';

IconData partyIcon(PartyKind k) => switch (k) {
  PartyKind.accreditation => Icons.verified_user_outlined,
  PartyKind.transferCompany => Icons.account_balance_outlined,
  PartyKind.subAgency => Icons.groups_outlined,
  PartyKind.carrier => Icons.local_shipping_outlined,
  PartyKind.member => Icons.person_outline,
  PartyKind.customer => Icons.person_outline,
  PartyKind.supplier => Icons.storefront_outlined,
};

/// «لنا 1,200.00» / «علينا 300.00» / «مسدَّد».
String balanceLabel(int b) =>
    b > 0
        ? 'لنا ${formatCents(b)}'
        : b < 0
        ? 'علينا ${formatCents(-b)}'
        : 'مسدَّد';

/// The balance of a party, green when owed to us, red when we owe.
class PartyBalance extends StatelessWidget {
  const PartyBalance(this.balance, {super.key, this.size = 15});
  final int balance;
  final double size;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.end,
    mainAxisSize: MainAxisSize.min,
    children: [
      Money(
        balance.abs(),
        size: size,
        color: balance > 0 ? Tw.accentInk : (balance < 0 ? Tw.danger : Tw.ink3),
      ),
      Text(
        balance > 0 ? 'لنا' : (balance < 0 ? 'علينا' : 'مسدَّد'),
        style: Ds.secondary.copyWith(fontSize: 12),
      ),
    ],
  );
}

/// An accreditation's «لنا» and «علينا», each on its own line.
class SplitBalance extends StatelessWidget {
  const SplitBalance(this.p, {super.key});
  final Party p;
  @override
  Widget build(BuildContext context) {
    Widget line(String label, int v, Color c) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label ', style: Ds.secondary.copyWith(fontSize: 12)),
        Money(v, size: 13.5, color: c),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (p.toUs > 0) line('لنا', p.toUs, Tw.accentInk),
        if (p.toThem > 0) line('علينا', p.toThem, Tw.danger),
        if (p.toUs == 0 && p.toThem == 0)
          Text('مسدَّد', style: Ds.secondary.copyWith(fontSize: 12)),
      ],
    );
  }
}

/// A party's movements: one account, or an accreditation's «لنا» and
/// «علينا» merged by date (each line tagged), with the running net.
Future<({int opening, List<StatementLine> lines})> partyStatement(
  AppServices s,
  Party p,
) async {
  if (!p.separate) return s.ledger.statement(p.account.id);
  final a = await s.ledger.statement(p.account.id);
  final b = await s.ledger.statement(p.payable!.id);
  final all = [
    for (final l in a.lines) (l, 'لنا'),
    for (final l in b.lines) (l, 'علينا'),
  ]..sort((x, y) {
    final d = x.$1.date.compareTo(y.$1.date);
    return d != 0 ? d : x.$1.number.compareTo(y.$1.number);
  });
  var running = 0;
  return (
    opening: 0,
    lines: [
      for (final (l, side) in all)
        StatementLine(
          entryId: l.entryId,
          number: l.number,
          date: l.date,
          memo: l.memo,
          kind: l.kind,
          debit: l.debit,
          credit: l.credit,
          balance: running += l.debit - l.credit,
          lineMemo: side,
          reversed: l.reversed,
        ),
    ],
  );
}

/// «تسوية»: settles «لنا» against «علينا» of an accreditation.
Future<void> showSettleBucketsSheet(BuildContext context, Party p) async {
  final max = p.toUs < p.toThem ? p.toUs : p.toThem;
  final c = TextEditingController(
    text: formatCentsShort(max).replaceAll(',', ''),
  );
  final memo = TextEditingController();
  await showAppSheet<void>(
    context,
    (ctx) => AppSheet(
      title: 'تسوية — ${p.name}',
      footer: ErpButton(
        label: 'تنفيذ التسوية',
        icon: Icons.compare_arrows,
        onPressed: () async {
          final v = parseCents(c.text);
          if (v == null || v <= 0) {
            showToast(ctx, 'اكتب المبلغ', ToastType.warning);
            return;
          }
          final ok = await runPosting(
            ctx,
            (s) => s.parties.settleBuckets(p.account.id, v, memo: memo.text),
            done: 'تمت التسوية',
          );
          if (ok && ctx.mounted) Navigator.pop(ctx);
        },
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FigsRow(
            flat: true,
            figs: [
              (formatCentsShort(p.toUs), 'لنا', Tw.accentInk),
              (formatCentsShort(p.toThem), 'علينا', Tw.danger),
              (formatCentsShort(max), 'الحد الأقصى', null),
            ],
          ),
          const SheetLabel('مبلغ التسوية'),
          AmountField(controller: c),
          const SheetLabel('البيان'),
          MemoField(controller: memo, hint: 'اختياري'),
          const Caption(
            'يُخصم المبلغ من «لنا» ومن «علينا» معًا، دون أي حركة في الصناديق.',
          ),
        ],
      ),
    ),
  );
  disposeLater([c, memo]);
}

List<HelpItem> partiesHelp(PartyKind k) => [
  HelpItem(
    '',
    'لكل ${k.label} حساب جارٍ واحد في شجرة الحسابات تحت «${k.plural}». الرصيد المدين «لنا» (هو مدين لنا)، والدائن «علينا» (نحن مدينون له).',
  ),
  const HelpItem(
    '',
    'كل عملية قيد متوازن: «دين لنا» و«دين علينا» يطلبان الحساب المقابل (الصندوق الذي دُفع منه أو قُبض فيه، أو إيراد، أو طرف آخر)، فلا يتغير رصيد من لا شيء.',
  ),
  if (k.separate)
    const HelpItem(
      '',
      'للمعتمد رصيدان منفصلان كما في نظام الويب: «لنا» (حساب تحت «المعتمدون») و«علينا» (حساب تحت «المعتمدون — علينا»). لا يتقاصّان وحدهما: عند تسجيل مبلغ له وعليه دين لنا تختار «خصم كامل» أو «مخصص» أو «تأجيل»، وزر «تسوية» يخصم أحدهما من الآخر متى شئت.',
    )
  else
    const HelpItem(
      '',
      'الدين لنا والدين علينا للطرف نفسه يتقاصّان تلقائيًا في حسابه؛ الرصيد الظاهر هو الصافي.',
    ),
  if (k == PartyKind.accreditation)
    const HelpItem(
      '',
      '«راتب مع وساطة»: يدخل المبلغ كاملًا إلى الصندوق، ونسبة الوساطة إيراد لنا، والباقي دين علينا للمعتمد.',
    ),
  if (k == PartyKind.subAgency)
    const HelpItem(
      '',
      '«حصة دورة»: أرباح الوكالة من عمود W في الدورة؛ نسبة الشركة إيراد لنا («أرباح الوكالات الفرعية») والباقي للوكالة. «مكافأة» مصروف لنا، تُدفع الآن من صندوق أو تبقى في حساب الوكالة.',
    ),
];

// ------------------------------------------------------------------ list

class PartiesPage extends StatefulWidget {
  const PartiesPage({super.key, required this.kind});
  final PartyKind kind;
  @override
  State<PartiesPage> createState() => _PartiesPageState();
}

class _PartiesPageState extends State<PartiesPage> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final k = widget.kind;
    return BooksPage(
      title: k.plural,
      help: partiesHelp(k),
      load: (s) => s.parties.list(k),
      fab:
          (context, _) => FloatingActionButton.extended(
            heroTag: 'party',
            onPressed: () => showNewPartySheet(context, k),
            icon: const Icon(Icons.add),
            label: Text('${k.label} جديد'),
          ),
      build: (context, data, reload) {
        final all = data as List<Party>;
        final toUs = all.fold(0, (n, p) => n + p.toUs);
        final toThem = all.fold(0, (n, p) => n + p.toThem);
        final q = _q.trim();
        final shown = [
          for (final p in all)
            if (q.isEmpty || p.name.contains(q) || p.code.contains(q)) p,
        ];
        return [
          FigsRow(
            figs: [
              (formatCentsShort(toUs), 'لنا', Tw.accentInk),
              (
                formatCentsShort(toThem),
                'علينا',
                toThem > 0 ? Tw.danger : null,
              ),
              (formatCentsShort(toUs - toThem), 'الصافي', null),
            ],
          ),
          gap,
          if (all.length > 6) ...[
            SheetSearch(
              hint: 'ابحث بالاسم أو الرمز',
              onChanged: (v) => setState(() => _q = v),
            ),
            gap,
          ],
          SectionLabel(
            '${all.length} ${k.label}',
            trailing: TextButton.icon(
              onPressed: () => showImportSheet(context, k),
              icon: const Icon(Icons.upload_outlined, size: 17),
              label: const Text('رفع أرصدة'),
            ),
          ),
          if (shown.isEmpty)
            EmptyState(
              icon: partyIcon(k),
              title: all.isEmpty ? 'لا ${k.plural} بعد' : 'لا نتائج',
              message:
                  all.isEmpty
                      ? 'أضف أول ${k.label} من الزر في الأسفل، أو ارفع الأرصدة دفعة واحدة.'
                      : 'جرّب اسمًا آخر.',
            )
          else
            GroupList(
              children: [
                for (final p in shown)
                  ListRow(
                    title: p.name,
                    leading: IconChip(
                      partyIcon(k),
                      color: Tw.accentInk,
                      bg: Tw.accentSoft,
                    ),
                    subtitle: Text(
                      [
                        if (p.pinned) 'مثبّت',
                        if (p.code.isNotEmpty) p.code,
                        if (p.percentBp > 0) '${formatPercent(p.percentBp)}٪',
                        p.account.code,
                      ].join(' · '),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (p.separate)
                          SplitBalance(p)
                        else
                          PartyBalance(p.balance),
                        const RowChevron(),
                      ],
                    ),
                    onTap:
                        () => openPage(
                          context,
                          PartyPage(accountId: p.account.id),
                        ),
                  ),
              ],
            ),
        ];
      },
    );
  }
}

// ---------------------------------------------------------------- detail

enum PartyOp {
  salary,
  share,
  debtToThem,
  debtToUs,
  receive,
  pay,
  transfer,
  reward,
  returned,
}

extension PartyOpX on PartyOp {
  String get label => switch (this) {
    PartyOp.salary => 'راتب مع وساطة',
    PartyOp.share => 'حصة دورة',
    PartyOp.debtToThem => 'دين علينا',
    PartyOp.debtToUs => 'دين لنا',
    PartyOp.receive => 'قبض منه',
    PartyOp.pay => 'دفع له',
    PartyOp.transfer => 'تحويل إلى طرف',
    PartyOp.reward => 'مكافأة',
    PartyOp.returned => 'مرتجع',
  };

  IconData get icon => switch (this) {
    PartyOp.salary => Icons.payments_outlined,
    PartyOp.share => Icons.pie_chart_outline,
    PartyOp.debtToThem => Icons.call_received,
    PartyOp.debtToUs => Icons.call_made,
    PartyOp.receive => Icons.south_west,
    PartyOp.pay => Icons.north_east,
    PartyOp.transfer => Icons.swap_horiz,
    PartyOp.reward => Icons.card_giftcard_outlined,
    PartyOp.returned => Icons.undo,
  };
}

List<PartyOp> opsOf(PartyKind k) => [
  if (k == PartyKind.accreditation) PartyOp.salary,
  if (k == PartyKind.subAgency) PartyOp.share,
  PartyOp.receive,
  PartyOp.pay,
  PartyOp.debtToUs,
  PartyOp.debtToThem,
  PartyOp.transfer,
  if (k == PartyKind.subAgency || k == PartyKind.member) PartyOp.reward,
  if (k == PartyKind.transferCompany || k == PartyKind.accreditation)
    PartyOp.returned,
];

class PartyPage extends StatelessWidget {
  const PartyPage({super.key, required this.accountId});
  final int accountId;

  @override
  Widget build(BuildContext context) => BooksPage(
    title: 'ملف الطرف',
    actions: (context, data) {
      final d =
          data
              as ({
                Party? party,
                ({int opening, List<StatementLine> lines}) st,
              });
      final p = d.party;
      if (p == null) return const [];
      return [
        ExportButton(
          name: 'كشف ${p.name}',
          doc:
              (s) async => ReportDocs.statement(
                workspace: s.workspace.name,
                account: p.account,
                from: null,
                to: Ledger.today(),
                opening: d.st.opening,
                lines: d.st.lines,
              ),
        ),
      ];
    },
    help: const [
      HelpItem(
        '',
        'الرصيد والحركات من القيود مباشرة. اضغط أي حركة لعرض قيدها أو إلغائه بقيد عكسي.',
      ),
      HelpItem(
        '',
        'الأزرار في الأعلى تسجّل العمليات على هذا الطرف؛ كل واحدة قيد واحد متوازن.',
      ),
    ],
    load:
        (s) async => (
          party: await s.parties.ofAccount(accountId),
          st: await partyStatement(
            s,
            (await s.parties.ofAccount(accountId)) ??
                Party(
                  id: 0,
                  kind: PartyKind.customer,
                  account: (await s.ledger.account(accountId))!,
                ),
          ),
        ),
    build: (context, data, reload) {
      final d =
          data
              as ({
                Party? party,
                ({int opening, List<StatementLine> lines}) st,
              });
      final p = d.party;
      if (p == null) {
        return const [
          EmptyState(
            icon: Icons.person_off_outlined,
            title: 'غير موجود',
            message: '',
          ),
        ];
      }
      final lines = d.st.lines.reversed.toList();
      return [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: panelDecoration(radius: Ds.radiusL),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconChip(
                    partyIcon(p.kind),
                    color: Tw.accentInk,
                    bg: Tw.accentSoft,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.name,
                          style: Ds.body.copyWith(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          [
                            p.kind.label,
                            if (p.code.isNotEmpty) p.code,
                            if (p.phone.isNotEmpty) p.phone,
                            if (p.percentBp > 0)
                              '${formatPercent(p.percentBp)}٪',
                          ].join(' · '),
                          style: Ds.secondary,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: p.pinned ? 'إلغاء التثبيت' : 'تثبيت في الأعلى',
                    onPressed:
                        () => runPosting(
                          context,
                          (s) => s.parties.update(p, pinned: !p.pinned),
                        ),
                    icon: Icon(
                      p.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                      color: Tw.ink2,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (p.separate)
                FigsRow(
                  flat: true,
                  figs: [
                    (formatCentsShort(p.toUs), 'لنا عنده', Tw.accentInk),
                    (
                      formatCentsShort(p.toThem),
                      'علينا له',
                      p.toThem > 0 ? Tw.danger : null,
                    ),
                    (formatCentsShort(p.net), 'الصافي', null),
                  ],
                )
              else ...[
                Text(
                  p.balance > 0
                      ? 'لنا عنده'
                      : (p.balance < 0 ? 'علينا له' : 'الرصيد'),
                  style: Ds.secondary,
                ),
                Money(
                  p.balance.abs(),
                  size: 30,
                  weight: FontWeight.w800,
                  color:
                      p.balance > 0
                          ? Tw.accentInk
                          : (p.balance < 0 ? Tw.danger : null),
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final op in opsOf(p.kind))
                    ActionChip(
                      avatar: Icon(op.icon, size: 18, color: Tw.accentInk),
                      label: Text(op.label),
                      onPressed: () => showPartyOpSheet(context, p, op),
                    ),
                  if (p.separate)
                    ActionChip(
                      avatar: Icon(
                        Icons.compare_arrows,
                        size: 18,
                        color:
                            p.toUs > 0 && p.toThem > 0 ? Tw.accentInk : Tw.ink3,
                      ),
                      label: const Text('تسوية'),
                      onPressed:
                          p.toUs > 0 && p.toThem > 0
                              ? () => showSettleBucketsSheet(context, p)
                              : () => showToast(
                                context,
                                'التسوية عند وجود دين لنا ودين علينا معًا',
                                ToastType.info,
                              ),
                    ),
                ],
              ),
            ],
          ),
        ),
        gap,
        GroupList(
          children: [
            HubRow(
              icon: Icons.edit_outlined,
              title: 'تعديل البيانات',
              subtitle: p.note.isEmpty ? null : p.note,
              onTap: () => showEditPartySheet(context, p),
            ),
            if (p.separate) ...[
              HubRow(
                icon: Icons.receipt_long_outlined,
                title: 'كشف «لنا» بفترة',
                onTap:
                    () => openPage(context, StatementPage(account: p.account)),
              ),
              HubRow(
                icon: Icons.receipt_long_outlined,
                title: 'كشف «علينا» بفترة',
                onTap:
                    () => openPage(context, StatementPage(account: p.payable!)),
              ),
            ] else
              HubRow(
                icon: Icons.receipt_long_outlined,
                title: 'كشف حساب بفترة',
                onTap:
                    () => openPage(context, StatementPage(account: p.account)),
              ),
            if (p.kind == PartyKind.subAgency)
              HubRow(
                icon: Icons.groups_outlined,
                title: 'أعضاء الوكالة',
                subtitle: 'لكل دورة من ورقتها في جدول الإدارة',
                onTap: () => openPage(context, AgencyMembersPage(party: p)),
              ),
            HubRow(
              icon:
                  p.account.archived
                      ? Icons.unarchive_outlined
                      : Icons.archive_outlined,
              title: p.account.archived ? 'إعادة من الأرشيف' : 'أرشفة',
              subtitle: p.account.archived ? null : 'عندما يصبح رصيده صفرًا',
              onTap:
                  () => runPosting(
                    context,
                    (s) =>
                        s.ledger.setArchived(p.account.id, !p.account.archived),
                    done: 'تم',
                  ),
            ),
          ],
        ),
        gap,
        SectionLabel('الحركات', trailing: Text('${lines.length}')),
        if (lines.isEmpty)
          const EmptyState(
            icon: Icons.receipt_long_outlined,
            title: 'لا حركات',
            message: 'العمليات على هذا الطرف تظهر هنا.',
          )
        else
          GroupList(
            children: [for (final l in lines.take(300)) StatementRow(line: l)],
          ),
      ];
    },
  );
}

// ------------------------------------------------------- agency members

/// «أعضاء الوكالة»: the members of a sub-agency in each cycle (saved when
/// the cycle's agency sheets are read from Google in «ترحيل الدورة»).
class AgencyMembersPage extends StatefulWidget {
  const AgencyMembersPage({super.key, required this.party});
  final Party party;
  @override
  State<AgencyMembersPage> createState() => _AgencyMembersPageState();
}

class _AgencyMembersPageState extends State<AgencyMembersPage> {
  int? _cycle;
  String _q = '';

  @override
  Widget build(BuildContext context) => BooksPage(
    title: 'أعضاء ${widget.party.name}',
    help: const [
      HelpItem(
        '',
        'أعضاء الوكالة الفرعية في كل دورة: رقم المستخدم والاسم وعمود W من ورقتها في جدول الإدارة. يُحفظون عند «من Google» في ترحيل الدورة.',
      ),
    ],
    load: (s) => s.cyclePosting.agencyMembers(widget.party.account.id),
    build: (context, data, reload) {
      final all = data as List<AgencyMember>;
      final cycles = <int, String>{
        for (final m in all) m.cycleId!: m.cycle ?? '',
      };
      final cycle = _cycle ?? cycles.keys.firstOrNull;
      final q = _q.trim();
      final shown = [
        for (final m in all)
          if (m.cycleId == cycle &&
              (q.isEmpty || m.id.contains(q) || m.name.contains(q)))
            m,
      ];
      final total = shown.fold(0, (n, m) => n + m.w);
      if (all.isEmpty) {
        return [
          const EmptyState(
            icon: Icons.groups_outlined,
            title: 'لا أعضاء محفوظون',
            message:
                'افتح «ترحيل الدورة» لدورة واضغط «من Google» في حصص الوكالات: تُقرأ ورقة الوكالة ويُحفظ أعضاؤها.',
          ),
        ];
      }
      return [
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final e in cycles.entries)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: FilterPill(
                    label: e.value,
                    count: '',
                    selected: e.key == cycle,
                    onTap: () => setState(() => _cycle = e.key),
                  ),
                ),
            ],
          ),
        ),
        gap,
        FigsRow(
          figs: [
            ('${shown.length}', 'عضو', null),
            (formatCentsShort(total), 'مجموع W', Tw.accentInk),
          ],
        ),
        gap,
        SheetSearch(
          hint: 'ابحث برقم المستخدم أو الاسم',
          onChanged: (v) => setState(() => _q = v),
        ),
        gap,
        GroupList(
          children: [
            for (final m in shown.take(500))
              ListRow(
                title: m.name.isEmpty ? m.id : m.name,
                leading: IconChip(Icons.person_outline),
                subtitle: Text(m.id),
                trailing: Money(m.w),
              ),
          ],
        ),
      ];
    },
  );
}

// ------------------------------------------------------------- op sheet

Future<void> showPartyOpSheet(BuildContext context, Party party, PartyOp op) =>
    showAppSheet<void>(context, (_) => _PartyOpSheet(party: party, op: op));

class _PartyOpSheet extends StatefulWidget {
  const _PartyOpSheet({required this.party, required this.op});
  final Party party;
  final PartyOp op;
  @override
  State<_PartyOpSheet> createState() => _PartyOpSheetState();
}

class _PartyOpSheetState extends State<_PartyOpSheet> {
  final _amount = TextEditingController();
  final _pct = TextEditingController();
  final _memo = TextEditingController();
  final _cycle = TextEditingController();
  final _rate = TextEditingController();
  String _date = Ledger.today();
  String _base = 'USD';
  FundInfo? _fund;
  Account? _counter;
  Account? _target;
  bool _payNow = false;
  bool _busy = false;

  /// The operations that take an amount in a foreign fund's currency.
  bool get _fxOp =>
      op == PartyOp.receive || op == PartyOp.returned || op == PartyOp.pay;

  bool get _foreign => _usesFund && _fxOp && (_fund?.foreign ?? false);

  /// «خصم كامل» 0 / «مخصص» 1 / «تأجيل» 2; −1 not chosen yet.
  int _offsetMode = -1;
  final _offsetCtrl = TextEditingController();

  PartyOp get op => widget.op;

  /// The web ERP's receivable-offset choice: something is credited to an
  /// accreditation that owes us.
  bool get _asksOffset =>
      party.separate &&
      party.toUs > 0 &&
      const {
        PartyOp.salary,
        PartyOp.debtToThem,
        PartyOp.receive,
        PartyOp.returned,
        PartyOp.transfer,
      }.contains(op);

  /// The part of the amount the offset can take.
  int get _offsetBase {
    final a = AmountField.cents(_amount) ?? 0;
    if (_foreign) {
      // The amount is in the fund's currency: the offset is in the books'.
      final r = parseRate(_rate.text);
      return r == null ? 0 : (a / r).round();
    }
    if (op == PartyOp.salary) {
      return a - percentOf(a, parsePercentBp(_pct.text) ?? 0);
    }
    return a;
  }

  int? get _offset {
    if (!_asksOffset) return null;
    final full = party.toUs < _offsetBase ? party.toUs : _offsetBase;
    return switch (_offsetMode) {
      0 => full < 0 ? 0 : full,
      1 => parseCents(_offsetCtrl.text),
      2 => 0,
      _ => null,
    };
  }

  Party get party => widget.party;

  bool get _usesFund =>
      op == PartyOp.salary ||
      op == PartyOp.receive ||
      op == PartyOp.pay ||
      op == PartyOp.returned ||
      (op == PartyOp.reward && _payNow);
  bool get _usesCounter =>
      op == PartyOp.debtToUs || op == PartyOp.debtToThem || op == PartyOp.share;
  bool get _usesPct =>
      op == PartyOp.salary || op == PartyOp.share || op == PartyOp.debtToThem;

  @override
  void initState() {
    super.initState();
    if (op == PartyOp.salary || op == PartyOp.share) {
      _pct.text = party.percentBp == 0 ? '' : formatPercent(party.percentBp);
    }
    _init();
  }

  Future<void> _init() async {
    final s = AppScope.read(context);
    final fund = await defaultFund(s, foreign: false);
    final main = await s.ledger.byRole(Roles.mainFund);
    final base = await s.ledger.baseCurrency();
    if (!mounted) return;
    setState(() {
      _fund = fund;
      _base = base;
      if (op == PartyOp.debtToUs || op == PartyOp.debtToThem) _counter = main;
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _pct.dispose();
    _memo.dispose();
    _cycle.dispose();
    _offsetCtrl.dispose();
    _rate.dispose();
    super.dispose();
  }

  Future<void> _pickFund() async {
    final a = await pickFund(
      context,
      selectedId: _fund?.account.id,
      foreign: _fxOp,
    );
    if (a == null || !mounted) return;
    final info = await AppScope.read(context).books.fundInfo(a.id);
    if (mounted) setState(() => _fund = info);
  }

  String get _counterTitle => switch (op) {
    PartyOp.debtToUs => 'مقابل (ما أعطيناه أو كسبناه)',
    PartyOp.debtToThem => 'مقابل (ما استلمناه)',
    _ => 'من حساب (مصدر المبلغ)',
  };

  String get _caption => switch (op) {
    PartyOp.salary =>
      'يدخل المبلغ كاملًا إلى الصندوق، والوساطة إيراد لنا، والباقي دين علينا للمعتمد.',
    PartyOp.share =>
      'المبلغ (عمود W) من الحساب المختار؛ نسبة الشركة إيراد لنا والباقي حصة الوكالة (علينا).',
    PartyOp.debtToUs =>
      'من حـ/ ${party.name} إلى حـ/ المقابل. اختر الصندوق إن دفعنا له نقدًا، أو إيرادًا إن كان المبلغ ربحًا لنا عليه.',
    PartyOp.debtToThem =>
      'من حـ/ المقابل إلى حـ/ ${party.name}. اختر الصندوق إن أودع لدينا نقدًا. نسبة الخصم (اختيارية) ربح لنا ويبقى علينا الصافي.',
    PartyOp.receive => 'من حـ/ الصندوق إلى حـ/ ${party.name}.',
    PartyOp.returned => 'مرتجع: مبلغ عاد من ${party.name} إلى الصندوق.',
    PartyOp.pay =>
      party.separate
          ? 'يسدّد ما علينا له أولًا، والزائد يصبح دينًا لنا عليه.'
          : 'من حـ/ ${party.name} إلى حـ/ الصندوق.',
    PartyOp.transfer => 'ينقص ما لنا عند ${party.name} ويزيد عند الطرف الآخر.',
    PartyOp.reward =>
      'مصروف مكافأة يُضاف لحساب ${party.name}، ويُدفع الآن من صندوق إن اخترت.',
  };

  Widget? _preview() {
    final a = AmountField.cents(_amount) ?? 0;
    final bp = parsePercentBp(_pct.text) ?? 0;
    final off = _offset ?? 0;
    if (a <= 0 || (bp <= 0 && off <= 0)) return null;
    final figs = <(String, String, Color?)>[];
    switch (op) {
      case PartyOp.salary:
        final b = percentOf(a, bp);
        if (b > 0) figs.add((formatCentsShort(b), 'وساطة لنا', Tw.accentInk));
        if (off > 0) figs.add((formatCentsShort(off), 'خصم من دين لنا', null));
        figs.add((formatCentsShort(a - b - off), 'علينا للمعتمد', null));
      case PartyOp.share:
        final c = percentOf(a, bp);
        figs.add((formatCentsShort(c), 'حصة الشركة', Tw.accentInk));
        figs.add((formatCentsShort(a - c), 'حصة الوكالة', null));
      case PartyOp.debtToThem:
        final rest = a - off;
        final d = percentOf(rest, bp);
        if (off > 0) figs.add((formatCentsShort(off), 'خصم من دين لنا', null));
        if (d > 0) figs.add((formatCentsShort(d), 'ربح الخصم', Tw.accentInk));
        figs.add((formatCentsShort(rest - d), 'علينا (الصافي)', null));
      default:
        figs.add((formatCentsShort(off), 'خصم من دين لنا', null));
        figs.add((
          formatCentsShort(a - off),
          op == PartyOp.transfer ? 'علينا له' : 'إيداع علينا',
          null,
        ));
    }
    return FigsRow(flat: true, figs: figs);
  }

  Future<void> _save() async {
    final amount = AmountField.cents(_amount);
    if (amount == null || amount <= 0) {
      showToast(context, 'اكتب المبلغ', ToastType.warning);
      return;
    }
    final bp = _pct.text.trim().isEmpty ? 0 : parsePercentBp(_pct.text);
    if (bp == null) {
      showToast(context, 'النسبة بين 0 و100', ToastType.warning);
      return;
    }
    if (_usesFund && _fund == null) {
      showToast(context, 'اختر الصندوق', ToastType.warning);
      return;
    }
    if (_usesCounter && _counter == null) {
      showToast(context, 'اختر الحساب المقابل', ToastType.warning);
      return;
    }
    if (op == PartyOp.transfer && _target == null) {
      showToast(context, 'اختر الطرف المحوَّل إليه', ToastType.warning);
      return;
    }
    final rate = parseRate(_rate.text);
    if (_foreign && op != PartyOp.pay && rate == null) {
      showToast(context, 'اكتب سعر الصرف', ToastType.warning);
      return;
    }
    final offset = _offset;
    if (_asksOffset && offset == null) {
      showToast(context, Parties.offsetRequired, ToastType.warning);
      return;
    }
    final id = party.account.id;
    final memo = _memo.text;
    setState(() => _busy = true);
    final ok = await runPosting(context, (s) {
      final p = s.parties;
      return switch (op) {
        PartyOp.salary => p.salaryWithBrokerage(
          id,
          amount,
          fundId: _fund!.account.id,
          brokerageBp: bp,
          offset: offset,
          memo: memo,
          date: _date,
        ),
        PartyOp.share => p.cycleShare(
          id,
          amount,
          counterId: _counter!.id,
          companyBp: bp,
          cycle: _cycle.text.trim(),
          memo: memo,
          date: _date,
        ),
        PartyOp.debtToUs => p.debtToUs(
          id,
          amount,
          counterId: _counter!.id,
          memo: memo,
          date: _date,
        ),
        PartyOp.debtToThem => p.debtToThem(
          id,
          amount,
          counterId: _counter!.id,
          discountBp: bp,
          offset: offset,
          memo: memo,
          date: _date,
        ),
        PartyOp.receive => p.receive(
          id,
          amount,
          fundId: _fund!.account.id,
          offset: offset,
          memo: memo,
          date: _date,
          rate: _foreign ? rate : null,
        ),
        PartyOp.returned => p.receive(
          id,
          amount,
          fundId: _fund!.account.id,
          offset: offset,
          memo: memo,
          date: _date,
          returned: true,
          rate: _foreign ? rate : null,
        ),
        PartyOp.pay => p.pay(
          id,
          amount,
          fundId: _fund!.account.id,
          memo: memo,
          date: _date,
        ),
        PartyOp.transfer => p.transfer(
          id,
          _target!.id,
          amount,
          offset: offset,
          memo: memo,
          date: _date,
        ),
        PartyOp.reward => p.reward(
          id,
          amount,
          fundId: _payNow ? _fund?.account.id : null,
          memo: memo,
          date: _date,
        ),
      };
    }, done: 'سُجّلت العملية');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final preview = _usesPct || _asksOffset ? _preview() : null;
    return AppSheet(
      title: '${op.label} — ${party.name}',
      footer: ErpButton(
        label: 'تسجيل',
        icon: Icons.check,
        loading: _busy,
        onPressed: _save,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetLabel(
            op == PartyOp.share
                ? 'المبلغ (عمود W)'
                : (_foreign
                    ? 'المبلغ بـ${currencyName(_fund!.currency)}'
                    : 'المبلغ'),
            first: true,
          ),
          AmountField(
            controller: _amount,
            autofocus: true,
            onChanged: (_) => setState(() {}),
          ),
          if (_foreign)
            FxFields(
              fund: _fund!,
              base: _base,
              inflow: op != PartyOp.pay,
              rate: _rate,
              amount: AmountField.cents(_amount),
              onChanged: () => setState(() {}),
            ),
          if (_usesPct) ...[
            SheetLabel(switch (op) {
              PartyOp.salary => 'نسبة الوساطة ٪',
              PartyOp.share => 'نسبة الشركة ٪',
              _ => 'نسبة الخصم ٪ (اختياري)',
            }),
            ErpTextField(
              controller: _pct,
              hint: '0',
              ltr: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
          if (_asksOffset) ...[
            SheetLabel(
              'عليه دين لنا ${formatCents(party.toUs)}: هل يُخصم من هذا المبلغ؟',
            ),
            SegmentedChoice(
              options: const ['خصم كامل', 'مخصص', 'تأجيل'],
              selected: _offsetMode,
              onChanged: (i) => setState(() => _offsetMode = i),
            ),
            if (_offsetMode == 1) ...[
              const SizedBox(height: 8),
              ErpTextField(
                controller: _offsetCtrl,
                hint: 'المبلغ المخصوم من دين لنا',
                ltr: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ],
            Caption(switch (_offsetMode) {
              0 =>
                'يُسدَّد دين لنا من هذا المبلغ بقدر ما يغطّي، والباقي «علينا».',
              1 => 'يُخصم المبلغ المكتوب من دين لنا، والباقي «علينا».',
              2 =>
                'تأجيل: يبقى دين لنا كما هو، ويُسجَّل المبلغ كله «علينا». يظهر الاثنان معًا في ملفه حتى تسوّيهما.',
              _ => 'اختر قبل التسجيل.',
            }),
          ],
          if (preview != null) ...[const SizedBox(height: 10), preview],
          const SheetLabel('التفاصيل'),
          FormRows(
            children: [
              if (op == PartyOp.reward)
                FormRow(
                  'ادفعها الآن من صندوق',
                  Switch(
                    value: _payNow,
                    onChanged: (v) => setState(() => _payNow = v),
                  ),
                ),
              if (_usesFund)
                FormRow(
                  op == PartyOp.pay
                      ? 'من الصندوق'
                      : (op == PartyOp.reward ? 'من الصندوق' : 'إلى الصندوق'),
                  PickerValue(
                    text: _fund?.account.name ?? 'اختر',
                    placeholder: _fund == null,
                    onTap: _pickFund,
                  ),
                ),
              if (_usesCounter)
                FormRow(
                  _counterTitle,
                  PickerValue(
                    text: _counter?.name ?? 'اختر الحساب',
                    placeholder: _counter == null,
                    onTap: () async {
                      final a = await pickAccount(
                        context,
                        title: _counterTitle,
                        selectedId: _counter?.id,
                        where:
                            (a) =>
                                a.id != party.account.id &&
                                a.id != party.payable?.id,
                      );
                      if (a != null) setState(() => _counter = a);
                    },
                  ),
                ),
              if (op == PartyOp.transfer)
                FormRow(
                  'إلى',
                  PickerValue(
                    text: _target?.name ?? 'اختر الطرف',
                    placeholder: _target == null,
                    onTap: () async {
                      final s = AppScope.read(context);
                      final ids = {
                        for (final x in await s.reports.partyBalances())
                          x.account.id,
                      };
                      if (!context.mounted) return;
                      final a = await pickAccount(
                        context,
                        title: 'الطرف المحوَّل إليه',
                        selectedId: _target?.id,
                        where:
                            (a) =>
                                a.id != party.account.id &&
                                a.id != party.payable?.id &&
                                ids.contains(a.id),
                      );
                      if (a != null) setState(() => _target = a);
                    },
                  ),
                ),
              if (op == PartyOp.share)
                FormRow(
                  'الدورة',
                  ErpTextField(
                    controller: _cycle,
                    hint: 'اسم الدورة (اختياري)',
                  ),
                  block: true,
                ),
              FormRow(
                'التاريخ',
                DateValue(
                  value: _date,
                  onChanged: (v) => setState(() => _date = v),
                ),
              ),
            ],
          ),
          const SheetLabel('البيان'),
          MemoField(controller: _memo, hint: 'اختياري'),
          Caption(_caption),
        ],
      ),
    );
  }
}

// ------------------------------------------------------ new / edit party

Future<void> showNewPartySheet(BuildContext context, PartyKind kind) =>
    showAppSheet<void>(context, (_) => _PartyFormSheet(kind: kind));

Future<void> showEditPartySheet(BuildContext context, Party p) =>
    showAppSheet<void>(context, (_) => _PartyFormSheet(kind: p.kind, party: p));

class _PartyFormSheet extends StatefulWidget {
  const _PartyFormSheet({required this.kind, this.party});
  final PartyKind kind;
  final Party? party;
  @override
  State<_PartyFormSheet> createState() => _PartyFormSheetState();
}

class _PartyFormSheetState extends State<_PartyFormSheet> {
  late final _name = TextEditingController(text: widget.party?.name ?? '');
  late final _code = TextEditingController(text: widget.party?.code ?? '');
  late final _phone = TextEditingController(text: widget.party?.phone ?? '');
  late final _pct = TextEditingController(
    text:
        (widget.party?.percentBp ?? 0) == 0
            ? ''
            : formatPercent(widget.party!.percentBp),
  );
  late final _note = TextEditingController(text: widget.party?.note ?? '');
  final _opening = TextEditingController();
  bool _openingToUs = false;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _code, _phone, _pct, _note, _opening]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final bp = _pct.text.trim().isEmpty ? 0 : parsePercentBp(_pct.text);
    if (bp == null) {
      showToast(context, 'النسبة بين 0 و100', ToastType.warning);
      return;
    }
    final opening =
        _opening.text.trim().isEmpty ? 0 : AmountField.cents(_opening);
    if (opening == null || opening < 0) {
      showToast(context, 'الرصيد الافتتاحي غير صحيح', ToastType.warning);
      return;
    }
    setState(() => _busy = true);
    final p = widget.party;
    final ok = await runPosting(
      context,
      (s) =>
          p == null
              ? s.parties.add(
                widget.kind,
                _name.text,
                code: _code.text,
                phone: _phone.text,
                percentBp: bp,
                note: _note.text,
                opening: _openingToUs ? opening : -opening,
              )
              : s.parties.update(
                p,
                name: _name.text,
                code: _code.text,
                phone: _phone.text,
                percentBp: bp,
                note: _note.text,
              ),
      done: p == null ? 'أُضيف' : 'حُفظ',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.kind;
    final pctLabel = k.percentLabel;
    return AppSheet(
      title:
          widget.party == null
              ? '${k.label} جديد'
              : 'تعديل ${widget.party!.name}',
      footer: ErpButton(
        label: 'حفظ',
        icon: Icons.check,
        loading: _busy,
        onPressed: _save,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetLabel('الاسم', first: true),
          ErpTextField(controller: _name, hint: 'الاسم'),
          const SheetLabel('بيانات (اختيارية)'),
          FormRows(
            children: [
              FormRow(
                'الرمز',
                SizedBox(
                  width: 160,
                  child: ErpTextField(controller: _code, hint: '—', ltr: true),
                ),
              ),
              FormRow(
                'الهاتف',
                SizedBox(
                  width: 160,
                  child: ErpTextField(
                    controller: _phone,
                    hint: '—',
                    ltr: true,
                    keyboardType: TextInputType.phone,
                  ),
                ),
              ),
              if (pctLabel != null)
                FormRow(
                  '$pctLabel ٪',
                  SizedBox(
                    width: 100,
                    child: ErpTextField(
                      controller: _pct,
                      hint: '0',
                      ltr: true,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SheetLabel('ملاحظة'),
          MemoField(controller: _note, hint: 'اختياري'),
          if (widget.party == null) ...[
            const SheetLabel('الرصيد الافتتاحي (اختياري)'),
            AmountField(controller: _opening),
            const SizedBox(height: 8),
            SegmentedChoice(
              options: const ['علينا له', 'لنا عنده'],
              selected: _openingToUs ? 1 : 0,
              onChanged: (i) => setState(() => _openingToUs = i == 1),
            ),
            const Caption(
              'يُقيَّد الرصيد الافتتاحي مقابل «أرصدة افتتاحية» في حقوق الملكية.',
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- import

Future<void> showImportSheet(BuildContext context, PartyKind kind) =>
    showAppSheet<void>(context, (_) => _ImportSheet(kind: kind));

class _ImportSheet extends StatefulWidget {
  const _ImportSheet({required this.kind});
  final PartyKind kind;
  @override
  State<_ImportSheet> createState() => _ImportSheetState();
}

class _ImportSheetState extends State<_ImportSheet> {
  final _text = TextEditingController();
  bool _toUs = false;
  String _date = Ledger.today();
  bool _busy = false;

  /// 0 paste, 1 a file (Excel / CSV), 2 a Google sheet link.
  int _source = 0;

  /// Rows read from a file or a sheet, and where from.
  List<ImportRow>? _table;
  String _from = '';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  List<ImportRow> get _rows =>
      _source == 0 ? Parties.parsePasted(_text.text) : (_table ?? const []);

  Future<void> _pickFile() async {
    try {
      final f = await pickSpreadsheetFile();
      if (f == null || !mounted) return;
      var name = f.sheetNames.isEmpty ? null : f.sheetNames.first;
      if (f.sheetNames.length > 1) {
        name = await _pickSheet(f.sheetNames);
        if (name == null) return;
      }
      setState(() {
        _table = Parties.parseTable(f.rowsOf(name));
        _from = f.sheetNames.length > 1 ? '${f.fileName} · $name' : f.fileName;
      });
    } catch (e) {
      if (mounted) showToast(context, '$e', ToastType.error);
    }
  }

  Future<String?> _pickSheet(List<String> names) => showAppSheet<String>(
    context,
    (ctx) => AppSheet(
      title: 'الورقة',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final n in names)
            ChoiceTile(
              icon: Icons.grid_on_outlined,
              label: n,
              onTap: () => Navigator.pop(ctx, n),
            ),
        ],
      ),
    ),
  );

  Future<void> _pickLink() async {
    final s = AppScope.read(context);
    if (!s.auth.isConnected) {
      showToast(
        context,
        'اربط حساب Google من الإعدادات أولًا',
        ToastType.warning,
      );
      return;
    }
    final file = await askSpreadsheetLink(context, s.sheets);
    if (file == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final meta = await withSheetsRetry(
        () => s.sheets.getSpreadsheet(file.id),
      );
      final names = [for (final x in meta.sheets) x.title];
      if (!mounted) return;
      var name = names.isEmpty ? null : names.first;
      if (names.length > 1) {
        name = await _pickSheet(names);
        if (name == null) return;
      }
      final rows =
          name == null
              ? <List<String>>[]
              : await withSheetsRetry(
                () => s.sheets.valuesGet(
                  file.id,
                  "'${name!.replaceAll("'", "''")}'!A:D",
                ),
              );
      if (!mounted) return;
      setState(() {
        _table = Parties.parseTable(rows);
        _from = '${file.name} · $name';
      });
    } catch (e) {
      if (mounted) showToast(context, 'تعذر قراءة الورقة: $e', ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final ok = [
      for (final r in rows)
        if (r.valid) r,
    ];
    final bad = rows.length - ok.length;
    final total = ok.fold(0, (n, r) => n + r.amount);
    return AppSheet(
      title: 'رفع أرصدة ${widget.kind.plural}',
      footer: ErpButton(
        label: ok.isEmpty ? 'تسجيل' : 'تسجيل ${ok.length} رصيدًا',
        icon: Icons.check,
        loading: _busy,
        onPressed:
            ok.isEmpty
                ? null
                : () async {
                  setState(() => _busy = true);
                  final done = await runPosting(
                    context,
                    (s) => s.parties.importRows(
                      widget.kind,
                      ok,
                      toUs: _toUs,
                      date: _date,
                    ),
                    done: 'سُجّلت الأرصدة',
                  );
                  if (!context.mounted) return;
                  setState(() => _busy = false);
                  if (done) Navigator.pop(context);
                },
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedChoice(
            options: const ['لصق', 'ملف Excel', 'رابط Google'],
            selected: _source,
            onChanged:
                (i) => setState(() {
                  _source = i;
                  _table = null;
                  _from = '';
                }),
          ),
          if (_source == 0) ...[
            const SheetLabel('سطر لكل طرف: الاسم ثم المبلغ'),
            TextField(
              controller: _text,
              minLines: 5,
              maxLines: 10,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'أحمد\t1200\nمكتب النور\t350.5',
                filled: true,
                fillColor: Tw.surface2,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(13),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 8),
            ErpButton(
              label: 'لصق',
              icon: Icons.content_paste,
              kind: ErpButtonKind.indigoSoft,
              height: 40,
              onPressed: () async {
                final t = await pasteText();
                if (t != null) setState(() => _text.text = t);
              },
            ),
          ] else ...[
            const SizedBox(height: 12),
            ErpButton(
              label:
                  _source == 1
                      ? 'اختر ملف Excel أو CSV'
                      : 'لصق رابط Google Sheet',
              icon:
                  _source == 1
                      ? Icons.upload_file_outlined
                      : Icons.link_outlined,
              kind: ErpButtonKind.indigoSoft,
              height: 42,
              loading: _busy && _table == null,
              onPressed: _source == 1 ? _pickFile : _pickLink,
            ),
            if (_from.isNotEmpty) Caption(_from),
            const Caption(
              'الأعمدة كما في الويب: A الكود، B الاسم، C المبلغ (الصف الأول عناوين). أو عمودان: الاسم والمبلغ.',
            ),
          ],
          if (rows.isNotEmpty) ...[
            const SheetLabel('المعاينة'),
            FormRows(
              children: [
                for (final r in rows.take(8))
                  FormRow(
                    [
                      if (r.code.isNotEmpty) r.code,
                      if (r.name.isNotEmpty) r.name,
                    ].join(' · '),
                    r.valid
                        ? Money(r.amount, size: 14)
                        : Text(
                          r.error ?? '',
                          style: TextStyle(color: Tw.danger, fontSize: 13),
                        ),
                  ),
              ],
            ),
            if (rows.length > 8) Caption('… و${rows.length - 8} صفًا آخر'),
          ],
          const SheetLabel('المبالغ'),
          SegmentedChoice(
            options: const ['علينا لهم', 'لنا عندهم'],
            selected: _toUs ? 1 : 0,
            onChanged: (i) => setState(() => _toUs = i == 1),
          ),
          const SizedBox(height: 8),
          FormRows(
            children: [
              FormRow(
                'التاريخ',
                DateValue(
                  value: _date,
                  onChanged: (v) => setState(() => _date = v),
                ),
              ),
            ],
          ),
          if (ok.isNotEmpty)
            Caption(
              '${ok.length} رصيدًا بمجموع ${formatCents(total)}${bad > 0 ? '، و$bad صفًا غير صالح لن يُسجَّل' : ''}. يُطابَق الطرف بالكود ثم بالاسم، ويُضاف غير الموجود، ويُسجَّل قيد افتتاحي واحد.',
            ),
        ],
      ),
    );
  }
}

/// Picks any party account (for registering a debt from the debts page).
Future<Party?> pickParty(BuildContext context, {String title = 'الطرف'}) async {
  final s = AppScope.read(context);
  final ids = {for (final x in await s.reports.partyBalances()) x.account.id};
  if (!context.mounted) return null;
  final a = await pickAccount(
    context,
    title: title,
    where: (a) => ids.contains(a.id),
  );
  if (a == null) return null;
  return s.parties.ofAccount(a.id);
}

/// For a new party picked by a debt form when none exist yet.
Future<void> askNewParty(BuildContext context) async {
  final kind = await showAppSheet<PartyKind>(
    context,
    (ctx) => AppSheet(
      title: 'نوع الطرف',
      child: Column(
        children: [
          for (final k in PartyKind.values)
            ChoiceTile(
              icon: partyIcon(k),
              label: k.label,
              onTap: () => Navigator.pop(ctx, k),
            ),
        ],
      ),
    ),
  );
  if (kind == null || !context.mounted) return;
  await showNewPartySheet(context, kind);
}
