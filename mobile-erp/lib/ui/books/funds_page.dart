// Flutter 3.50 deprecates its bundled Material exports; keep the SDK widgets.
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';

import '../../accounting/books.dart';
import '../../accounting/chart.dart';
import '../../accounting/currencies.dart';
import '../../accounting/ledger.dart';
import '../../accounting/money.dart';
import '../erp_theme.dart';
import '../erp_widgets.dart';
import '../help.dart';
import '../ui_kit.dart';
import 'accounts_page.dart';
import 'books_kit.dart';
import 'forms.dart';

const fundsHelp = [
  HelpItem(
    '',
    'الصندوق حساب نقدية: صندوق المكتب، حساب بنكي، محفظة إلكترونية… رصيده مجموع كل القيود عليه.',
  ),
  HelpItem(
    '',
    'لا يُسمح أن ينزل رصيد صندوق تحت الصفر: سند الصرف والتحويل والمصروف تُرفض إن لم يكفِ الرصيد.',
  ),
  HelpItem(
    '',
    'اضغط صندوقًا لعرض كشفه والقبض والصرف والتحويل منه. الصندوق بلا رصيد يمكن أرشفته.',
  ),
  HelpItem(
    'عملات أخرى',
    'الصندوق بعملة غير عملة الدفاتر (ليرة تركية، يورو…) يُحفظ رصيده بعملته. القبض فيه بسعر صرف تكتبه، والصرف منه بمتوسط تكلفته، والتحويل بين عملتين صرفٌ يُقيَّد فرقه ربحًا أو خسارة. «إعادة تقييم» تحدّث قيمته بسعر اليوم.',
  ),
  HelpItem(
    'الصندوق الرئيسي',
    'يُختار تلقائيًا في النماذج وترحيل الدورات. غيّره من صفحة الصندوق: «تعيين كصندوق رئيسي».',
  ),
];

class FundsPage extends StatelessWidget {
  const FundsPage({super.key});

  @override
  Widget build(BuildContext context) => BooksPage(
    title: 'الصناديق',
    help: fundsHelp,
    load:
        (s) async => (
          funds: await s.books.fundInfos(),
          base: await s.ledger.baseCurrency(),
        ),
    fab:
        (context, _) => FloatingActionButton.extended(
          heroTag: 'fund',
          onPressed: () => showNewFundSheet(context),
          icon: const Icon(Icons.add),
          label: const Text('صندوق جديد'),
        ),
    build: (context, data, reload) {
      final d = data as ({List<FundInfo> funds, String base});
      final funds = d.funds;
      final total = funds.fold(0, (n, f) => n + f.balance);
      final foreign = funds.where((f) => f.foreign).toList();
      return [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: panelDecoration(radius: Ds.radiusL),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('إجمالي النقدية (${d.base})', style: Ds.secondary),
              const SizedBox(height: 4),
              Money(total, size: 30, weight: FontWeight.w800),
              if (foreign.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'منها صناديق بعملات أخرى بقيمتها الدفترية: ${foreign.map((f) => fxText(f.fxBalance, f.currency)).join('، ')}',
                  style: Ds.caption,
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: ErpButton(
                      label: 'قبض',
                      icon: Icons.south_west,
                      height: 42,
                      kind: ErpButtonKind.indigoSoft,
                      onPressed:
                          () => showVoucherSheet(context, VoucherMode.receipt),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ErpButton(
                      label: 'صرف',
                      icon: Icons.north_east,
                      height: 42,
                      kind: ErpButtonKind.indigoSoft,
                      onPressed:
                          () => showVoucherSheet(context, VoucherMode.payment),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ErpButton(
                      label: 'تحويل',
                      icon: Icons.swap_horiz,
                      height: 42,
                      kind: ErpButtonKind.indigoSoft,
                      onPressed: () => showTransferSheet(context),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        gap,
        SectionLabel('الصناديق', trailing: Text('${funds.length}')),
        GroupList(
          children: [
            for (final f in funds)
              ListRow(
                title: f.account.name,
                leading: IconChip(
                  f.foreign
                      ? Icons.currency_exchange
                      : Icons.account_balance_wallet_outlined,
                  color: Tw.accentInk,
                  bg: Tw.accentSoft,
                ),
                subtitle: Text(
                  [
                    if (f.main) 'الصندوق الرئيسي',
                    if (f.foreign) currencyName(f.currency),
                    if (f.number.isNotEmpty) f.number,
                    if (f.country.isNotEmpty) f.country,
                    if (!f.main && !f.foreign && f.number.isEmpty)
                      f.account.code,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        FundAmountText(f),
                        if (f.foreign)
                          Text(
                            '≈ ${formatCents(f.balance)} ${d.base}',
                            textDirection: TextDirection.ltr,
                            style: Ds.secondary.copyWith(fontSize: 12),
                          ),
                      ],
                    ),
                    const RowChevron(),
                  ],
                ),
                onTap: () => openPage(context, FundPage(fund: f.account)),
              ),
          ],
        ),
      ];
    },
  );
}

/// One fund: balance, actions, details and its statement.
class FundPage extends StatelessWidget {
  const FundPage({super.key, required this.fund});
  final Account fund;

  @override
  Widget build(BuildContext context) => BooksPage(
    title: fund.name,
    help: fundsHelp,
    load:
        (s) async => (
          info: await s.books.fundInfo(fund.id),
          st: await s.ledger.statement(fund.id),
          base: await s.ledger.baseCurrency(),
        ),
    build: (context, data, reload) {
      final d =
          data
              as ({
                FundInfo? info,
                ({int opening, List<StatementLine> lines}) st,
                String base,
              });
      final f = d.info ?? FundInfo(account: fund, balance: 0, fxBalance: 0);
      final a = f.account;
      final lines = d.st.lines.reversed.toList();
      final details = [
        if (f.number.isNotEmpty) 'رقم ${f.number}',
        if (f.country.isNotEmpty) f.country,
        if (f.region.isNotEmpty) f.region,
      ].join(' · ');
      return [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: panelDecoration(radius: Ds.radiusL),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                f.foreign ? 'الرصيد بـ${currencyName(f.currency)}' : 'الرصيد',
                style: Ds.secondary,
              ),
              const SizedBox(height: 4),
              FundAmountText(f, size: 30),
              if (f.foreign) ...[
                const SizedBox(height: 4),
                Text(
                  'قيمته في الدفاتر ${fxText(f.balance, d.base)}'
                  '${f.averageRate == null ? '' : ' · متوسط التكلفة ${rateText(f.averageRate!, f.currency, d.base)}'}',
                  style: Ds.caption,
                ),
              ],
              if (details.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(details, style: Ds.caption),
              ],
              if (f.main || a.archived) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    if (f.main)
                      const StatusBadge(
                        'الصندوق الرئيسي',
                        small: true,
                        tone: Tone.success,
                      ),
                    if (a.archived) const StatusBadge('مؤرشف', small: true),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: ErpButton(
                      label: 'قبض',
                      icon: Icons.south_west,
                      height: 42,
                      kind: ErpButtonKind.indigoSoft,
                      onPressed:
                          a.archived
                              ? null
                              : () => showVoucherSheet(
                                context,
                                VoucherMode.receipt,
                                fundId: a.id,
                              ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ErpButton(
                      label: 'صرف',
                      icon: Icons.north_east,
                      height: 42,
                      kind: ErpButtonKind.indigoSoft,
                      onPressed:
                          a.archived
                              ? null
                              : () => showVoucherSheet(
                                context,
                                VoucherMode.payment,
                                fundId: a.id,
                              ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ErpButton(
                      label: 'تحويل',
                      icon: Icons.swap_horiz,
                      height: 42,
                      kind: ErpButtonKind.indigoSoft,
                      onPressed:
                          a.archived
                              ? null
                              : () => showTransferSheet(context, fromId: a.id),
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
              icon: Icons.info_outline,
              title: 'تفاصيل الصندوق',
              subtitle: 'الرقم، الدولة، المنطقة، العملة',
              onTap:
                  () => showFundDetailsSheet(
                    context,
                    f,
                    base: d.base,
                    hasLines: d.st.lines.isNotEmpty,
                  ),
            ),
            if (!f.main && !f.foreign && !a.archived)
              HubRow(
                icon: Icons.star_outline,
                title: 'تعيين كصندوق رئيسي',
                subtitle: 'يُختار تلقائيًا في النماذج',
                onTap: () async {
                  final ok = await confirmDialog(
                    context,
                    icon: Icons.star_outline,
                    title: 'تعيين «${a.name}» صندوقًا رئيسيًا؟',
                    body:
                        'يُختار تلقائيًا في السندات وترحيل الدورات. الأرصدة لا تتغير.',
                    confirmLabel: 'تعيين',
                  );
                  if (!ok || !context.mounted) return;
                  await runPosting(
                    context,
                    (s) => s.books.setMainFund(a.id),
                    done: 'أصبح الصندوق الرئيسي',
                  );
                },
              ),
            if (f.foreign && !a.archived)
              HubRow(
                icon: Icons.price_change_outlined,
                title: 'إعادة تقييم بسعر جديد',
                subtitle: 'تحديث قيمته في الدفاتر بسعر اليوم',
                onTap: () => showRevalueSheet(context, f, base: d.base),
              ),
            HubRow(
              icon: Icons.drive_file_rename_outline,
              title: 'تغيير الاسم',
              onTap: () async {
                final name = await askName(
                  context,
                  'اسم الصندوق',
                  initial: a.name,
                );
                if (name == null || !context.mounted) return;
                await runPosting(
                  context,
                  (s) => s.ledger.renameAccount(a.id, name),
                  done: 'تم',
                );
              },
            ),
            if (!f.main)
              HubRow(
                icon:
                    a.archived
                        ? Icons.unarchive_outlined
                        : Icons.archive_outlined,
                title: a.archived ? 'إعادة من الأرشيف' : 'أرشفة الصندوق',
                subtitle: a.archived ? null : 'عندما يصبح رصيده صفرًا',
                onTap:
                    () => runPosting(
                      context,
                      (s) => s.ledger.setArchived(a.id, !a.archived),
                      done: 'تم',
                    ),
              ),
            HubRow(
              icon: Icons.receipt_long_outlined,
              title: 'كشف الحساب بفترة',
              onTap: () => openPage(context, StatementPage(account: a)),
            ),
          ],
        ),
        gap,
        SectionLabel('الحركات', trailing: Text('${lines.length}')),
        if (lines.isEmpty)
          const EmptyState(
            icon: Icons.receipt_long_outlined,
            title: 'لا حركات',
            message: 'كل قبض أو صرف أو تحويل على هذا الصندوق يظهر هنا.',
          )
        else
          GroupList(
            children: [
              for (final l in lines.take(200))
                StatementRow(line: l, currency: f.foreign ? f.currency : null),
            ],
          ),
      ];
    },
  );
}

/// «تفاصيل الصندوق»: number, country, region, note and (while it has no
/// entries) its currency.
Future<void> showFundDetailsSheet(
  BuildContext context,
  FundInfo f, {
  required String base,
  required bool hasLines,
}) async {
  final number = TextEditingController(text: f.number);
  final country = TextEditingController(text: f.country);
  final region = TextEditingController(text: f.region);
  final note = TextEditingController(text: f.note);
  var currency = f.foreign ? f.currency : base;
  await showAppSheet<void>(
    context,
    (ctx) => StatefulBuilder(
      builder:
          (ctx, setLocal) => AppSheet(
            title: 'تفاصيل ${f.account.name}',
            footer: ErpButton(
              label: 'حفظ',
              icon: Icons.check,
              onPressed: () async {
                final ok = await runPosting(
                  ctx,
                  (s) => s.books.saveFundInfo(
                    f.account.id,
                    number: number.text,
                    country: country.text,
                    region: region.text,
                    note: note.text,
                    currency: currency,
                  ),
                  done: 'حُفظت التفاصيل',
                );
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetLabel('رقم الصندوق / الحساب', first: true),
                ErpTextField(controller: number, hint: 'اختياري', ltr: true),
                const SheetLabel('الدولة'),
                ErpTextField(controller: country, hint: 'اختياري'),
                const SheetLabel('المنطقة'),
                ErpTextField(controller: region, hint: 'اختياري'),
                const SheetLabel('ملاحظة'),
                ErpTextField(controller: note, hint: 'اختياري'),
                const SheetLabel('العملة'),
                FormRows(
                  children: [
                    FormRow(
                      'عملة الصندوق',
                      PickerValue(
                        text: currencyLabel(currency),
                        onTap:
                            hasLines || f.main
                                ? null
                                : () async {
                                  final c = await pickCurrency(
                                    ctx,
                                    selected: currency,
                                  );
                                  if (c != null) setLocal(() => currency = c);
                                },
                      ),
                    ),
                  ],
                ),
                Caption(
                  f.main
                      ? 'الصندوق الرئيسي بعملة الدفاتر دائمًا.'
                      : hasLines
                      ? 'على الصندوق قيود؛ لا تتغير عملته. لعملة أخرى أنشئ صندوقًا جديدًا وحوّل إليه.'
                      : 'يمكن تغيير العملة ما دام الصندوق بلا قيود.',
                ),
              ],
            ),
          ),
    ),
  );
  disposeLater([number, country, region, note]);
}

/// «إعادة تقييم»: values what a foreign fund holds at a new rate.
Future<void> showRevalueSheet(
  BuildContext context,
  FundInfo f, {
  required String base,
}) async {
  final rate = TextEditingController(
    text: f.averageRate == null ? '' : formatRate(f.averageRate!),
  );
  await showAppSheet<void>(
    context,
    (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final r = parseRate(rate.text);
        final target = r == null ? null : (f.fxBalance / r).round();
        final diff = target == null ? 0 : target - f.balance;
        return AppSheet(
          title: 'إعادة تقييم ${f.account.name}',
          footer: ErpButton(
            label: 'تسجيل إعادة التقييم',
            icon: Icons.check,
            onPressed:
                r == null || diff == 0
                    ? null
                    : () async {
                      final ok = await runPosting(
                        ctx,
                        (s) => s.books.revalue(f.account.id, r),
                        done: 'سُجّلت إعادة التقييم',
                      );
                      if (ok && ctx.mounted) Navigator.pop(ctx);
                    },
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetLabel(
                'السعر الجديد: كم ${f.currency} مقابل ${ltr('1 $base')}',
                first: true,
              ),
              RateField(controller: rate, onChanged: (_) => setLocal(() {})),
              const SizedBox(height: 10),
              FigsRow(
                flat: true,
                figs: [
                  (formatCentsShort(f.balance), 'القيمة الحالية', null),
                  (
                    target == null ? '—' : formatCentsShort(target),
                    'القيمة الجديدة',
                    null,
                  ),
                  (
                    formatCentsShort(diff),
                    diff >= 0 ? 'ربح فرق العملة' : 'خسارة فرق العملة',
                    diff > 0 ? Tw.accentInk : (diff < 0 ? Tw.danger : null),
                  ),
                ],
              ),
              Caption(
                'الرصيد ${fxText(f.fxBalance, f.currency)} لا يتغير؛ تتغير قيمته في الدفاتر بـ$base، والفرق يُقيَّد في «أرباح / خسائر فرق التصريف».',
              ),
            ],
          ),
        );
      },
    ),
  );
  disposeLater([rate]);
}

/// A statement line: memo, date, movement and the running balance (in
/// the fund's [currency] when given, with the books' value below).
class StatementRow extends StatelessWidget {
  const StatementRow({
    super.key,
    required this.line,
    this.natural = true,
    this.debitNormal = true,
    this.currency,
  });
  final StatementLine line;
  final bool natural;
  final bool debitNormal;
  final String? currency;

  @override
  Widget build(BuildContext context) {
    final l = line;
    final move = l.debit - l.credit;
    final shownBalance = debitNormal ? l.balance : -l.balance;
    final fx = currency != null && l.fx != null;
    return ListRow(
      title: l.memo,
      titleColor: l.reversed || l.kind == EntryKind.reversal ? Tw.ink3 : null,
      subtitle: Text(
        '${l.lineMemo.isEmpty ? '' : '${l.lineMemo} · '}${dateLabel(l.date)} · #${l.number}${l.reversed ? ' · مُلغى' : ''}${fx ? ' · ${formatCents(move)}' : ''}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Money(fx ? l.fx! : (debitNormal ? move : -move), signColor: true),
          Text(
            fx
                ? '${formatCents(l.fxBalance ?? 0)} $currency'
                : formatCents(shownBalance),
            textDirection: TextDirection.ltr,
            style: Ds.secondary.copyWith(fontSize: 12.5),
          ),
        ],
      ),
      onTap: () => showEntrySheet(context, l.entryId),
    );
  }
}

// ---------------------------------------------------------------- expenses

const expensesHelp = [
  HelpItem(
    '',
    'المصروف يُقيَّد على بند من بنود «مصاريف تشغيلية» ويُدفع من صندوق، أو بالآجل على حساب مورد/دائن.',
  ),
  HelpItem(
    '',
    'البنود حسابات في الشجرة؛ أضف ما تحتاجه من «إدارة البنود». مجموع المصاريف يظهر في قائمة الدخل.',
  ),
  HelpItem(
    '',
    'لحذف مصروف افتحه واضغط «إلغاء القيد»: يُسجَّل قيد عكسي ويعود المبلغ إلى الصندوق.',
  ),
];

class ExpensesPage extends StatefulWidget {
  const ExpensesPage({super.key});
  @override
  State<ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends State<ExpensesPage> {
  int _range = 0; // this month, last month, this year, all

  (String?, String?) get _dates {
    final now = DateTime.now();
    return switch (_range) {
      0 => (isoDate(DateTime(now.year, now.month)), null),
      1 => (
        isoDate(DateTime(now.year, now.month - 1)),
        isoDate(DateTime(now.year, now.month, 0)),
      ),
      2 => (isoDate(DateTime(now.year)), null),
      _ => (null, null),
    };
  }

  @override
  Widget build(BuildContext context) => BooksPage(
    key: ValueKey(_range),
    title: 'المصاريف',
    help: expensesHelp,
    fab:
        (context, _) => FloatingActionButton.extended(
          heroTag: 'expense',
          onPressed: () => showExpenseSheet(context),
          icon: const Icon(Icons.add),
          label: const Text('مصروف'),
        ),
    load: (s) async {
      final (from, to) = _dates;
      final cats = await s.books.expenseCategories();
      final all = await s.ledger.accounts(archived: true);
      final expenseIds = {
        for (final a in all)
          if (a.type == AccountType.expense) a.id,
      };
      final b = await s.ledger.balances(from: from, to: to);
      final entries = await s.ledger.entries(
        from: from,
        to: to,
        kind: EntryKind.expense,
        limit: 300,
      );
      return (
        cats: cats,
        all: all,
        expenseIds: expenseIds,
        b: b,
        entries: entries,
      );
    },
    build: (context, data, reload) {
      final d =
          data
              as ({
                List<Account> cats,
                List<Account> all,
                Set<int> expenseIds,
                Map<int, int> b,
                List<JournalEntry> entries,
              });
      final byCat = [
        for (final a in d.all)
          if (d.expenseIds.contains(a.id) &&
              !a.isGroup &&
              (d.b[a.id] ?? 0) != 0)
            (a, d.b[a.id]!),
      ]..sort((x, y) => y.$2.compareTo(x.$2));
      final total = byCat.fold(0, (n, x) => n + x.$2);
      return [
        SegmentedChoice(
          options: const ['هذا الشهر', 'الماضي', 'هذه السنة', 'الكل'],
          selected: _range,
          onChanged: (i) => setState(() => _range = i),
        ),
        gap,
        Container(
          padding: const EdgeInsets.all(20),
          decoration: panelDecoration(radius: Ds.radiusL),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('إجمالي المصاريف', style: Ds.secondary),
              const SizedBox(height: 4),
              Money(total, size: 30, weight: FontWeight.w800),
            ],
          ),
        ),
        if (byCat.isNotEmpty) ...[
          gap,
          const SectionLabel('حسب البند'),
          GroupList(
            children: [
              for (final (a, v) in byCat)
                ListRow(
                  title: a.name,
                  leading: IconChip(
                    Icons.trending_down,
                    color: Tw.warn,
                    bg: Tw.warnSoft,
                  ),
                  subtitle: Text(
                    total == 0
                        ? ''
                        : '${(v * 100 / total).toStringAsFixed(0)}٪',
                  ),
                  trailing: Money(v),
                  onTap: () => openPage(context, StatementPage(account: a)),
                ),
            ],
          ),
        ],
        gap,
        SectionLabel(
          'المصاريف المسجلة',
          trailing: TextButton.icon(
            onPressed: () => _manageCategories(context, d.cats),
            icon: const Icon(Icons.tune, size: 17),
            label: const Text('إدارة البنود'),
          ),
        ),
        if (d.entries.isEmpty)
          const EmptyState(
            icon: Icons.receipt_long_outlined,
            title: 'لا مصاريف',
            message: 'سجّل أول مصروف من الزر في الأسفل.',
          )
        else
          GroupList(children: [for (final e in d.entries) EntryRow(entry: e)]),
      ];
    },
  );

  Future<void> _manageCategories(
    BuildContext context,
    List<Account> cats,
  ) async {
    await showAppSheet<void>(
      context,
      (ctx) => AppSheet(
        title: 'بنود المصاريف',
        footer: ErpButton(
          label: 'بند جديد',
          icon: Icons.add,
          onPressed: () async {
            final name = await askName(
              ctx,
              'بند مصروف جديد',
              hint: 'مثال: كهرباء',
            );
            if (name == null || !ctx.mounted) return;
            final ok = await runPosting(
              ctx,
              (s) => s.books.addExpenseCategory(name),
              done: 'أُضيف البند',
            );
            if (ok && ctx.mounted) Navigator.pop(ctx);
          },
        ),
        child: Column(
          children: [
            for (final c in cats)
              ChoiceTile(
                icon: Icons.label_outline,
                label: c.name,
                tail: Text(c.code, textDirection: TextDirection.ltr),
                onTap: () async {
                  final name = await askName(ctx, 'اسم البند', initial: c.name);
                  if (name == null || !ctx.mounted) return;
                  final ok = await runPosting(
                    ctx,
                    (s) => s.ledger.renameAccount(c.id, name),
                    done: 'تم',
                  );
                  if (ok && ctx.mounted) Navigator.pop(ctx);
                },
              ),
          ],
        ),
      ),
    );
  }
}
