import '../accounting/chart.dart';
import '../accounting/ledger.dart';
import '../accounting/money.dart';
import '../accounting/reports.dart';
import 'report_doc.dart';

/// The financial statements as [ReportDoc]s (rendered to PDF by
/// [PdfReports] or to Excel by `excelReport`).
abstract final class ReportDocs {
  static String m(int c) => c == 0 ? '—' : formatCents(c);

  static const months = [
    'كانون الثاني',
    'شباط',
    'آذار',
    'نيسان',
    'أيار',
    'حزيران',
    'تموز',
    'آب',
    'أيلول',
    'تشرين الأول',
    'تشرين الثاني',
    'كانون الأول',
  ];

  /// «2026-11-23» → «23 تشرين الثاني 2026» (an ISO date inside Arabic text
  /// is shown reversed).
  static String d(String? iso) {
    final x = iso == null ? null : DateTime.tryParse(iso);
    if (x == null) return iso ?? '';
    return '${x.day} ${months[x.month - 1]} ${x.year}';
  }

  // ------------------------------------------------------------ builders

  static ReportDoc statement({
    required String workspace,
    required Account account,
    required String? from,
    required String to,
    required int opening,
    required List<StatementLine> lines,
  }) {
    final nat = account.type.debitNormal ? 1 : -1;
    final debit = lines.fold(0, (n, l) => n + l.debit);
    final credit = lines.fold(0, (n, l) => n + l.credit);
    final closing = lines.isEmpty ? opening : lines.last.balance;
    return ReportDoc(
      title: 'كشف حساب: ${account.name}',
      subtitle:
          '$workspace · ${account.code} · ${from == null ? 'حتى $to' : 'من $from إلى $to'}',
      summary: [
        ('رصيد مدوّر', formatCents(nat * opening)),
        ('مدين', formatCents(debit)),
        ('دائن', formatCents(credit)),
        ('الرصيد', formatCents(nat * closing)),
      ],
      tables: [
        PdfTable(
          headers: const [
            'البيان',
            'التاريخ',
            'رقم القيد',
            'مدين',
            'دائن',
            'الرصيد',
          ],
          widths: const [3.2, 1.3, 0.9, 1.3, 1.3, 1.4],
          rows: [
            for (final l in lines)
              [
                '${l.memo}${l.reversed ? ' (مُلغى)' : ''}',
                l.date,
                '${l.number}',
                m(l.debit),
                m(l.credit),
                formatCents(nat * l.balance),
              ],
          ],
          total: [
            'المجموع',
            '',
            '',
            formatCents(debit),
            formatCents(credit),
            formatCents(nat * closing),
          ],
        ),
      ],
      note: 'الرصيد بطبيعة الحساب (${account.type.label}).',
    );
  }

  static ReportDoc trialBalance(
    String workspace,
    TrialBalance tb,
    String date,
  ) => ReportDoc(
    title: 'ميزان المراجعة',
    subtitle: '$workspace · حتى ${d(date)}',
    summary: [
      ('مجموع المدين', formatCents(tb.debit)),
      ('مجموع الدائن', formatCents(tb.credit)),
      ('الحالة', tb.balanced ? 'متوازن' : 'غير متوازن'),
    ],
    tables: [
      PdfTable(
        headers: const ['الحساب', 'الرمز', 'مدين', 'دائن'],
        widths: const [3.4, 1, 1.5, 1.5],
        rows: [
          for (final r in tb.rows)
            [r.account.name, r.account.code, m(r.debit), m(r.credit)],
        ],
        total: ['المجموع', '', formatCents(tb.debit), formatCents(tb.credit)],
      ),
    ],
  );

  static List<List<String>> nodeRows(AccountNode n, {int depth = 0}) => [
    if (depth > 0 && !n.isEmpty)
      ['${'   ' * (depth - 1)}${n.account.name}', formatCents(n.balance)],
    if (!n.isEmpty)
      for (final c in n.children) ...nodeRows(c, depth: depth + 1),
  ];

  static ReportDoc incomeStatement(
    String workspace,
    IncomeStatement r,
  ) => ReportDoc(
    title: 'قائمة الدخل',
    subtitle:
        '$workspace · ${r.from == null ? 'حتى ${r.to}' : 'من ${r.from} إلى ${r.to}'}',
    summary: [
      ('الإيرادات', formatCents(r.revenue.balance)),
      ('المصاريف', formatCents(r.expenses.balance)),
      (r.net >= 0 ? 'صافي الربح' : 'صافي الخسارة', formatCents(r.net.abs())),
    ],
    tables: [
      PdfTable(
        title: 'الإيرادات',
        headers: const ['الحساب', 'المبلغ'],
        rows: nodeRows(r.revenue),
        total: ['إجمالي الإيرادات', formatCents(r.revenue.balance)],
      ),
      PdfTable(
        title: 'المصاريف',
        headers: const ['الحساب', 'المبلغ'],
        rows: nodeRows(r.expenses),
        total: ['إجمالي المصاريف', formatCents(r.expenses.balance)],
      ),
    ],
  );

  static ReportDoc balanceSheet(String workspace, BalanceSheet r) => ReportDoc(
    title: 'الميزانية العمومية',
    subtitle: '$workspace · في ${d(r.date)}',
    summary: [
      ('الأصول', formatCents(r.assets.balance)),
      ('الخصوم', formatCents(r.liabilities.balance)),
      ('حقوق الملكية', formatCents(r.equityTotal)),
    ],
    tables: [
      PdfTable(
        title: 'الأصول',
        headers: const ['الحساب', 'المبلغ'],
        rows: nodeRows(r.assets),
        total: ['إجمالي الأصول', formatCents(r.assets.balance)],
      ),
      PdfTable(
        title: 'الخصوم',
        headers: const ['الحساب', 'المبلغ'],
        rows: nodeRows(r.liabilities),
        total: ['إجمالي الخصوم', formatCents(r.liabilities.balance)],
      ),
      PdfTable(
        title: 'حقوق الملكية',
        headers: const ['الحساب', 'المبلغ'],
        rows: [
          ...nodeRows(r.equity),
          ['صافي الربح غير المرحّل', formatCents(r.earnings)],
        ],
        total: ['إجمالي حقوق الملكية', formatCents(r.equityTotal)],
      ),
    ],
    note:
        r.balanced
            ? 'الأصول = الخصوم + حقوق الملكية.'
            : 'تنبيه: الميزانية غير متوازنة.',
  );

  static ReportDoc parties(
    String workspace,
    String title,
    List<({Account account, String groupRole, int balance})> list,
  ) {
    final toUs = list.fold(0, (n, p) => n + (p.balance > 0 ? p.balance : 0));
    final toThem = list.fold(0, (n, p) => n + (p.balance < 0 ? -p.balance : 0));
    return ReportDoc(
      title: title,
      subtitle: '$workspace · ${d(Ledger.today())}',
      summary: [
        ('لنا', formatCents(toUs)),
        ('علينا', formatCents(toThem)),
        ('الصافي', formatCents(toUs - toThem)),
      ],
      tables: [
        PdfTable(
          headers: const ['الطرف', 'الرمز', 'لنا', 'علينا'],
          widths: const [3.2, 1, 1.5, 1.5],
          rows: [
            for (final p in list)
              if (p.balance != 0)
                [
                  p.account.name,
                  p.account.code,
                  p.balance > 0 ? formatCents(p.balance) : '—',
                  p.balance < 0 ? formatCents(-p.balance) : '—',
                ],
          ],
          total: ['المجموع', '', formatCents(toUs), formatCents(toThem)],
        ),
      ],
    );
  }
}
