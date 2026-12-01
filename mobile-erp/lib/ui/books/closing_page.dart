// Flutter 3.50 deprecates its bundled Material exports; keep the SDK widgets.
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';

import '../../accounting/chart.dart';
import '../../accounting/money.dart';
import '../../app_services.dart';
import '../erp_theme.dart';
import '../erp_widgets.dart';
import '../help.dart';
import '../ui_kit.dart';
import 'books_kit.dart';

const closingHelp = [
  HelpItem(
    'إقفال السنة',
    'ينقل أرصدة الإيرادات والمصاريف حتى تاريخ الإقفال إلى «الأرباح المحتجزة» بقيد واحد، فتبدأ السنة التالية من صفر في قائمة الدخل. قائمة دخل السنة المقفلة تبقى كما هي (قيد الإقفال لا يدخلها)، والميزانية تُظهر الربح في الأرباح المحتجزة.',
  ),
  HelpItem(
    'قفل الفترة',
    'يمنع تسجيل أي قيد بتاريخ يقع في الفترة المقفلة، فلا تتغير أرقام سنة أُغلقت. إلغاء قيد قديم يُسجَّل بتاريخ اليوم فلا يمسّها. يمكن فتح القفل من هنا عند الحاجة لتصحيح، ثم إعادته.',
  ),
  HelpItem(
    'التراجع عن إقفال',
    'افتح قفل الفترة، ثم افتح «آخر إقفال» واضغط «إلغاء القيد»: يُلغى بتاريخه نفسه، فتعود أرصدة الإيرادات والمصاريف ويمكن الإقفال من جديد.',
  ),
];

/// «إقفال السنة والفترات»: closing entry preview, the closing itself and
/// the period lock.
class ClosingPage extends StatefulWidget {
  const ClosingPage({super.key});
  @override
  State<ClosingPage> createState() => _ClosingPageState();
}

class _ClosingPageState extends State<ClosingPage> {
  String? _date;
  bool _lock = true;
  bool _busy = false;

  /// The usual closing date: the end of last year, or today when last
  /// year is already closed.
  static String _defaultDate(JournalEntry? last) {
    final now = DateTime.now();
    final lastYearEnd = isoDate(DateTime(now.year - 1, 12, 31));
    if (last == null || last.date.compareTo(lastYearEnd) < 0) {
      return lastYearEnd;
    }
    return isoDate(DateTime(now.year, 12, 31));
  }

  @override
  Widget build(BuildContext context) => BooksPage(
    key: ValueKey(_date),
    title: 'إقفال السنة والفترات',
    help: closingHelp,
    load: (s) async {
      final last = await s.books.lastClosing();
      final date = _date ?? _defaultDate(last);
      return (
        last: last,
        date: date,
        lockedUntil: await s.ledger.lockedUntil(),
        results: await s.books.openResults(date),
        accounts: {
          for (final a in await s.ledger.accounts(archived: true)) a.id: a,
        },
      );
    },
    build: (context, data, reload) {
      final d =
          data
              as ({
                JournalEntry? last,
                String date,
                String? lockedUntil,
                ({Map<int, int> balances, int revenue, int expenses}) results,
                Map<int, Account> accounts,
              });
      final r = d.results;
      final net = r.revenue - r.expenses;
      final rows =
          r.balances.entries.toList()
            ..sort((a, b) => b.value.abs().compareTo(a.value.abs()));
      return [
        GroupList(
          children: [
            ListRow(
              title: 'آخر إقفال',
              leading: IconChip(Icons.lock_clock_outlined),
              subtitle: Text(
                d.last == null
                    ? 'لم تُقفل الدفاتر بعد'
                    : '${dateLabel(d.last!.date)} · القيد #${d.last!.number}',
              ),
              onTap:
                  d.last == null
                      ? null
                      : () => showEntrySheet(context, d.last!.id),
            ),
            ListRow(
              title: 'الفترة المقفلة',
              leading: IconChip(Icons.lock_outline),
              subtitle: Text(
                d.lockedUntil == null
                    ? 'لا قفل: كل التواريخ مفتوحة'
                    : 'حتى ${dateLabel(d.lockedUntil!)}',
              ),
              trailing: const RowChevron(),
              onTap: () => _editLock(context, d.lockedUntil),
            ),
          ],
        ),
        gap,
        const SectionLabel('إقفال جديد'),
        FormRows(
          onSurface: false,
          children: [
            FormRow(
              'تاريخ الإقفال',
              DateValue(
                value: d.date,
                onChanged: (v) => setState(() => _date = v),
              ),
            ),
            FormRow(
              'اقفل الفترة حتى هذا التاريخ',
              Switch(value: _lock, onChanged: (v) => setState(() => _lock = v)),
            ),
          ],
        ),
        gap,
        FigsRow(
          figs: [
            (formatCentsShort(r.revenue), 'الإيرادات', null),
            (formatCentsShort(r.expenses), 'المصاريف', null),
            (
              formatCentsShort(net),
              net >= 0 ? 'صافي الربح' : 'صافي الخسارة',
              net >= 0 ? Tw.accentInk : Tw.danger,
            ),
          ],
        ),
        Caption(
          r.balances.isEmpty
              ? 'لا إيرادات ولا مصاريف مفتوحة حتى ${dateLabel(d.date)}.'
              : 'يُصفَّر ${r.balances.length} حسابًا من الإيرادات والمصاريف، ويُضاف ${net >= 0 ? 'الربح إلى' : 'الخسارة على'} «الأرباح المحتجزة».',
        ),
        if (rows.isNotEmpty) ...[
          gap,
          const SectionLabel('الحسابات التي تُقفل'),
          GroupList(
            children: [
              for (final e in rows.take(30))
                ListRow(
                  title: d.accounts[e.key]?.name ?? '—',
                  leading: IconChip(
                    (d.accounts[e.key]?.type ?? AccountType.expense) ==
                            AccountType.revenue
                        ? Icons.trending_up
                        : Icons.trending_down,
                  ),
                  trailing: Money(e.value.abs()),
                ),
            ],
          ),
        ],
        gap,
        ErpButton(
          label: 'إقفال حتى ${dateLabel(d.date)}',
          icon: Icons.lock_clock_outlined,
          loading: _busy,
          onPressed:
              r.balances.isEmpty
                  ? null
                  : () async {
                    final ok = await confirmDialog(
                      context,
                      icon: Icons.lock_clock_outlined,
                      title: 'إقفال الدفاتر حتى ${dateLabel(d.date)}؟',
                      body:
                          'يُسجَّل قيد إقفال ينقل صافي ${formatCents(net)} إلى «الأرباح المحتجزة»${_lock ? '، وتُقفل الفترة فلا يُسجَّل قيد بتاريخ قبله' : ''}.',
                      confirmLabel: 'إقفال',
                    );
                    if (!ok || !context.mounted) return;
                    setState(() => _busy = true);
                    await runPosting(
                      context,
                      (s) => s.books.closeYear(d.date, lock: _lock),
                      done: 'أُقفلت الدفاتر',
                    );
                    if (mounted) setState(() => _busy = false);
                  },
        ),
      ];
    },
  );

  Future<void> _editLock(BuildContext context, String? current) async {
    final s = AppScope.read(context);
    final choice = await showAppSheet<int>(
      context,
      (ctx) => AppSheet(
        title: 'قفل الفترة',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ChoiceTile(
              icon: Icons.edit_calendar_outlined,
              label: current == null ? 'قفل حتى تاريخ' : 'تغيير تاريخ القفل',
              onTap: () => Navigator.pop(ctx, 1),
            ),
            if (current != null)
              ChoiceTile(
                icon: Icons.lock_open_outlined,
                label: 'فتح كل الفترات',
                danger: true,
                onTap: () => Navigator.pop(ctx, 2),
              ),
            const Caption('لا يُسجَّل ولا يُلغى قيد بتاريخ في الفترة المقفلة.'),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    if (choice == 2) {
      final ok = await confirmDialog(
        context,
        icon: Icons.lock_open_outlined,
        title: 'فتح الفترات المقفلة؟',
        body:
            'يصبح ممكنًا تسجيل قيود بتواريخ قديمة وتغيير أرقام السنوات المقفلة. أعد القفل بعد التصحيح.',
        confirmLabel: 'فتح',
        confirmKind: ErpButtonKind.danger,
      );
      if (!ok || !context.mounted) return;
      await runPosting(
        context,
        (s) => s.ledger.setLockedUntil(null),
        done: 'فُتحت الفترات',
      );
      return;
    }
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: parseIso(current ?? '') ?? DateTime(now.year - 1, 12, 31),
      firstDate: DateTime(2000),
      lastDate: now,
      locale: const Locale('ar'),
    );
    if (picked == null || !context.mounted) return;
    await runPosting(
      context,
      (_) => s.ledger.setLockedUntil(isoDate(picked)),
      done: 'قُفلت الفترة حتى ${dateLabel(isoDate(picked))}',
    );
  }
}
