// Flutter 3.50 deprecates its bundled Material exports; keep the SDK widgets.
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';

import '../../accounting/deferred.dart';
import '../../accounting/money.dart';
import '../../accounting/parties.dart';
import '../../app_services.dart';
import '../../data/app_database.dart';
import '../../services/search_service.dart';
import '../erp_theme.dart';
import '../erp_widgets.dart';
import '../help.dart';
import '../ui_kit.dart';
import 'books_kit.dart';
import 'members_page.dart';

const deferredHelp = [
  HelpItem(
    'رصيد المؤجل',
    'رواتب الأعضاء غير المدققين في كل دورة: كل رقم في جدول الوكيل لم يُدقَّق («مدقق») براتبه بعد خصم التحويل. لا يُحسب مؤجل لدورة قبل أول تدقيق فيها، كما في الويب.',
  ),
  HelpItem(
    'في الدفاتر',
    'المؤجل محفوظ في حساب «رواتب الأعضاء المؤجلة». كل زيادة فيه تُنقص «علينا» للمعتمد الرئيسي بقيد، وكل نقص يعيدها، فاختر المعتمد الرئيسي ليُسجَّل.',
  ),
  HelpItem(
    'التحديث',
    '«تحديث من دورة» يعيد حساب مؤجل الدورة من جدول الوكيل المحفوظ (أو من Google بعد مزامنتها). ما خُصم من راتب أو دُمج في دورة لا يعود بالتحديث.',
  ),
  HelpItem(
    'الدمج والتعديلات',
    'افتح العضو: «دمج في دورة» يجمع كل مؤجله في دورة واحدة ويجعله مدققًا فيها. «خصم» يأخذ من مؤجله أولًا والباقي دين عليه يُسدَّد من رواتبه المؤجلة القادمة. «إضافة» تُضاف لمؤجله من المعتمد الرئيسي، و«مكافأة» مصروف علينا.',
  ),
];

/// «رصيد المؤجل».
class DeferredPage extends StatefulWidget {
  const DeferredPage({super.key});
  @override
  State<DeferredPage> createState() => _DeferredPageState();
}

class _DeferredPageState extends State<DeferredPage> {
  /// null = all cycles.
  int? _cycle;
  String _q = '';

  @override
  Widget build(BuildContext context) => BooksPage(
    key: ValueKey(_cycle),
    title: 'رصيد المؤجل',
    help: deferredHelp,
    load: (s) async {
      final primaryId = await s.deferred.primaryAccreditation();
      return (
        total: await s.deferred.total(),
        held: await s.deferred.held(),
        primary:
            primaryId == null ? null : await s.parties.ofAccount(primaryId),
        lines: await s.deferred.lines(cycleId: _cycle),
        all: await s.deferred.lines(),
        cycles: await s.db.listCycles(),
        names: {
          for (final m in await s.search.members())
            if (m.name.isNotEmpty) m.id: m.name,
        },
      );
    },
    build: (context, data, reload) {
      final d =
          data
              as ({
                int total,
                int held,
                Party? primary,
                List<DeferredLine> lines,
                List<DeferredLine> all,
                List<Cycle> cycles,
                Map<String, String> names,
              });
      final withLines = {for (final l in d.all) l.cycleId};
      final q = _q.trim();
      final shown = [
        for (final l in d.lines)
          if (q.isEmpty ||
              l.memberId.contains(q) ||
              (d.names[l.memberId] ?? '').contains(q))
            l,
      ];
      final shownTotal = shown.fold(0, (n, l) => n + l.amount);
      return [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: panelDecoration(radius: Ds.radiusL),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('رصيد المؤجل (كل الدورات)', style: Ds.secondary),
              const SizedBox(height: 4),
              Money(d.total, size: 30, weight: FontWeight.w800),
              const SizedBox(height: 4),
              Text(
                '${{for (final l in d.all) l.memberId}.length} عضو · ${d.all.length} راتب',
                style: Ds.caption,
              ),
              if (d.held != d.total) ...[
                const SizedBox(height: 10),
                NoticeBox(
                  bg: Tw.warnSoft,
                  child: Text(
                    d.primary == null
                        ? 'في الدفاتر ${formatCents(d.held)}: اختر المعتمد الرئيسي ليُسجَّل الفرق.'
                        : 'في الدفاتر ${formatCents(d.held)}: اضغط «تسجيل الفرق».',
                    style: TextStyle(color: Tw.warn),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: ErpButton(
                      label: 'تحديث من دورة',
                      icon: Icons.refresh,
                      height: 42,
                      kind: ErpButtonKind.indigoSoft,
                      onPressed: () => _refresh(context, d.cycles),
                    ),
                  ),
                  if (d.held != d.total && d.primary != null) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: ErpButton(
                        label: 'تسجيل الفرق',
                        icon: Icons.check,
                        height: 42,
                        kind: ErpButtonKind.indigoSoft,
                        onPressed:
                            () => runPosting(
                              context,
                              (s) => s.deferred.sync(),
                              done: 'سُجّل الفرق',
                            ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        gap,
        GroupList(
          children: [
            ListRow(
              title: 'المعتمد الرئيسي',
              leading: IconChip(Icons.verified_outlined),
              subtitle: Text(
                d.primary?.name ?? 'لم يُختر: المؤجل لا يُسجَّل في الدفاتر',
              ),
              trailing: const RowChevron(),
              onTap: () => _pickPrimary(context, d.primary),
            ),
          ],
        ),
        gap,
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: FilterPill(
                  label: 'كل الدورات',
                  count: '',
                  selected: _cycle == null,
                  onTap: () => setState(() => _cycle = null),
                ),
              ),
              if (withLines.contains(0))
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: FilterPill(
                    label: 'تعديلات',
                    count: '',
                    selected: _cycle == 0,
                    onTap: () => setState(() => _cycle = 0),
                  ),
                ),
              for (final c in d.cycles)
                if (withLines.contains(c.id))
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: FilterPill(
                      label: c.name.isEmpty ? 'دورة #${c.id}' : c.name,
                      count: '',
                      selected: _cycle == c.id,
                      onTap: () => setState(() => _cycle = c.id),
                    ),
                  ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SheetSearch(
          hint: 'ابحث برقم المستخدم أو الاسم',
          onChanged: (v) => setState(() => _q = v),
        ),
        gap,
        SectionLabel(
          'الرواتب المؤجلة',
          trailing: Text('${shown.length} · ${formatCentsShort(shownTotal)}'),
        ),
        if (shown.isEmpty)
          EmptyState(
            icon: Icons.schedule_outlined,
            title: d.all.isEmpty ? 'لا رواتب مؤجلة' : 'لا نتائج',
            message:
                d.all.isEmpty
                    ? 'بعد تدقيق دورة اضغط «تحديث من دورة» ليُحسب مؤجلها.'
                    : 'جرّب رقمًا أو دورة أخرى.',
          )
        else
          GroupList(
            children: [
              for (final l in shown.take(300))
                ListRow(
                  title: d.names[l.memberId] ?? l.memberId,
                  leading: IconChip(
                    Icons.schedule_outlined,
                    color: Tw.accentInk,
                    bg: Tw.accentSoft,
                  ),
                  subtitle: Text(
                    '${l.memberId} · ${l.cycleName}${l.repaid > 0 ? ' · خُصم ${formatCentsShort(l.repaid)}' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [Money(l.amount), const RowChevron()],
                  ),
                  onTap:
                      () => openPage(
                        context,
                        MemberPage(
                          member: MemberSummary(
                            id: l.memberId,
                            name: d.names[l.memberId] ?? '',
                            cycles: 0,
                            lastCycle: '',
                            lastSalary: 0,
                          ),
                        ),
                      ),
                ),
            ],
          ),
      ];
    },
  );

  Future<void> _pickPrimary(BuildContext context, Party? current) async {
    final s = AppScope.read(context);
    final list = await s.parties.list(PartyKind.accreditation);
    if (!context.mounted) return;
    final picked = await showAppSheet<Party>(
      context,
      (ctx) => AppSheet(
        title: 'المعتمد الرئيسي',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (list.isEmpty)
              const Caption('أضف معتمدًا أولًا من «المعتمدون».'),
            for (final p in list)
              ChoiceTile(
                icon:
                    p.account.id == current?.account.id
                        ? Icons.check
                        : Icons.verified_outlined,
                label: p.name,
                selected: p.account.id == current?.account.id,
                onTap: () => Navigator.pop(ctx, p),
              ),
            const Caption(
              'المؤجل يُقتطع مما علينا لهذا المعتمد (رواتبه)، ويعود إليه حين يُدقَّق العضو أو يُدمج.',
            ),
          ],
        ),
      ),
    );
    if (picked == null || !context.mounted) return;
    await runPosting(context, (s) async {
      await s.deferred.setPrimaryAccreditation(picked.account.id);
      await s.deferred.sync();
    }, done: 'المعتمد الرئيسي: ${picked.name}');
  }

  Future<void> _refresh(BuildContext context, List<Cycle> cycles) async {
    final s = AppScope.read(context);
    if (cycles.isEmpty) {
      showToast(context, 'لا دورات مالية بعد', ToastType.warning);
      return;
    }
    final cycle = await showAppSheet<Cycle>(
      context,
      (ctx) => AppSheet(
        title: 'تحديث المؤجل من دورة',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final c in cycles)
              ChoiceTile(
                icon: Icons.calendar_today_outlined,
                label: c.name.isEmpty ? 'دورة #${c.id}' : c.name,
                tail: Text(c.agentSpreadsheetId == null ? 'ملفات' : 'Google'),
                onTap: () => Navigator.pop(ctx, c),
              ),
          ],
        ),
      ),
    );
    if (cycle == null || !context.mounted) return;
    var fromGoogle = false;
    if (cycle.agentSpreadsheetId != null && s.auth.isConnected) {
      fromGoogle = await confirmDialog(
        context,
        icon: Icons.cloud_sync_outlined,
        title: 'مزامنة الدورة من Google أولًا؟',
        body:
            'تُقرأ جداول الدورة من Google قبل الحساب، فيظهر آخر ما فيها. بدونها يُحسب من النسخة المحفوظة على الهاتف.',
        confirmLabel: 'مزامنة ثم تحديث',
        cancelLabel: 'من المحفوظ',
      );
      if (!context.mounted) return;
    }
    await runPosting(context, (s) async {
      if (fromGoogle) {
        final r = await s.cycles.syncCycle(cycle.id);
        if (!r.success) throw Exception(r.message);
      }
      final r = await s.deferred.rebuild(cycle.id);
      if (r.pending && context.mounted) {
        showToast(
          context,
          'لم تُدقَّق «${cycle.name}» بعد: لا مؤجل لها حتى أول تدقيق',
          ToastType.warning,
        );
      } else if (context.mounted) {
        showToast(
          context,
          'مؤجل «${cycle.name}»: ${r.lines} راتب بمجموع ${formatCents(r.total)}',
          ToastType.success,
        );
      }
    });
  }
}

/// «خصم» / «إضافة» / «مكافأة» for a member (by user number).
Future<void> showMemberAdjustSheet(
  BuildContext context,
  String memberId, {
  int initialKind = 0,
}) => showAppSheet<void>(
  context,
  (_) => _AdjustSheet(memberId: memberId, initialKind: initialKind),
);

class _AdjustSheet extends StatefulWidget {
  const _AdjustSheet({required this.memberId, required this.initialKind});
  final String memberId;
  final int initialKind;
  @override
  State<_AdjustSheet> createState() => _AdjustSheetState();
}

class _AdjustSheetState extends State<_AdjustSheet> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  late int _kind = widget.initialKind;
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final a = AmountField.cents(_amount);
    if (a == null || a <= 0) {
      showToast(context, 'اكتب المبلغ', ToastType.warning);
      return;
    }
    setState(() => _busy = true);
    final ok = await runPosting(context, (s) async {
      switch (_kind) {
        case 0:
          final r = await s.deferred.deduct(
            widget.memberId,
            a,
            note: _note.text,
          );
          if (r.debt > 0 && mounted) {
            showToast(
              context,
              'خُصم ${formatCents(r.fromDeferred)} من المؤجل، و${formatCents(r.debt)} دين على العضو',
              ToastType.info,
            );
          }
        case 1:
          await s.deferred.addToMember(widget.memberId, a, note: _note.text);
        default:
          await s.deferred.addToMember(
            widget.memberId,
            a,
            reward: true,
            note: _note.text,
          );
      }
    }, done: 'سُجّل التعديل');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'تعديل للعضو ${widget.memberId}',
    footer: ErpButton(
      label: 'تسجيل',
      icon: Icons.check,
      loading: _busy,
      onPressed: _save,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedChoice(
          options: const ['خصم', 'إضافة', 'مكافأة'],
          selected: _kind,
          onChanged: (i) => setState(() => _kind = i),
        ),
        const SheetLabel('المبلغ'),
        AmountField(controller: _amount, autofocus: true),
        const SheetLabel('ملاحظة'),
        MemoField(controller: _note, hint: 'اختياري'),
        Caption(switch (_kind) {
          0 =>
            'يُخصم من رواتبه المؤجلة (الأقدم أولًا)، وما لا يغطيه المؤجل يصبح دينًا عليه يُسدَّد من رواتبه المؤجلة القادمة.',
          1 =>
            'يُضاف إلى مؤجله ويُقتطع من «علينا» للمعتمد الرئيسي، كما في الويب.',
          _ =>
            'مكافأة منا: مصروف «مكافآت الأعضاء»، وتبقى مؤجلة له حتى تُدمج في دورة.',
        }),
      ],
    ),
  );
}

/// «دمج في دورة»: every deferred salary of a member into one cycle.
Future<void> showMergeSheet(BuildContext context, String memberId) async {
  final s = AppScope.read(context);
  final cycles = await s.db.listCycles();
  final total = await s.deferred.memberDeferred(memberId);
  if (!context.mounted) return;
  if (total <= 0) {
    showToast(context, 'لا رواتب مؤجلة لهذا العضو', ToastType.warning);
    return;
  }
  final target = await showAppSheet<Cycle>(
    context,
    (ctx) => AppSheet(
      title: 'دمج ${formatCents(total)} في دورة',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final c in cycles)
            ChoiceTile(
              icon: Icons.calendar_today_outlined,
              label: c.name.isEmpty ? 'دورة #${c.id}' : c.name,
              onTap: () => Navigator.pop(ctx, c),
            ),
          const Caption(
            'يُجمع كل مؤجل العضو في الدورة المختارة ويُسجَّل مدققًا فيها، ويعود المبلغ إلى «علينا» للمعتمد الرئيسي.',
          ),
        ],
      ),
    ),
  );
  if (target == null || !context.mounted) return;
  await runPosting(
    context,
    (s) => s.deferred.merge(memberId, target.id),
    done: 'دُمج المؤجل في ${target.name}',
  );
}

/// The member file section: deferred, debt, adjustments and the log.
class MemberDeferredSection extends StatelessWidget {
  const MemberDeferredSection({
    super.key,
    required this.memberId,
    required this.lines,
    required this.debt,
    required this.events,
  });
  final String memberId;
  final List<DeferredLine> lines;
  final int debt;
  final List<MemberEvent> events;

  @override
  Widget build(BuildContext context) {
    final total = lines.fold(0, (n, l) => n + l.amount);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('المؤجل والتعديلات'),
        FigsRow(
          figs: [
            (formatCentsShort(total), 'مؤجل له', Tw.accentInk),
            (formatCentsShort(debt), 'دين عليه', debt > 0 ? Tw.danger : null),
            ('${lines.length}', 'راتب مؤجل', null),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            for (final (i, label, icon) in [
              (0, 'خصم', Icons.remove_circle_outline),
              (1, 'إضافة', Icons.add_circle_outline),
              (2, 'مكافأة', Icons.card_giftcard_outlined),
            ]) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(
                child: ErpButton(
                  label: label,
                  icon: icon,
                  height: 40,
                  kind: ErpButtonKind.indigoSoft,
                  onPressed:
                      () => showMemberAdjustSheet(
                        context,
                        memberId,
                        initialKind: i,
                      ),
                ),
              ),
            ],
          ],
        ),
        if (lines.isNotEmpty) ...[
          const SizedBox(height: 10),
          GroupList(
            children: [
              for (final l in lines)
                ListRow(
                  title: l.cycleName,
                  leading: IconChip(Icons.schedule_outlined),
                  subtitle: Text(
                    [
                      if (l.salaryBefore > 0)
                        'الراتب ${formatCentsShort(l.salaryBefore)}',
                      if (l.repaid > 0) 'خُصم ${formatCentsShort(l.repaid)}',
                    ].join(' · '),
                  ),
                  trailing: Money(l.amount),
                ),
              HubRow(
                icon: Icons.merge_type,
                title: 'دمج في دورة',
                subtitle: 'كل المؤجل في دورة واحدة ويصبح مدققًا فيها',
                onTap: () => showMergeSheet(context, memberId),
              ),
            ],
          ),
        ],
        if (events.isNotEmpty) ...[
          const SizedBox(height: 10),
          GroupList(
            children: [
              for (final e in events.take(50))
                ListRow(
                  title: MemberEventKind.label(e.kind),
                  leading: IconChip(switch (e.kind) {
                    MemberEventKind.add => Icons.add_circle_outline,
                    MemberEventKind.reward => Icons.card_giftcard_outlined,
                    MemberEventKind.merge => Icons.merge_type,
                    MemberEventKind.debtRepay => Icons.task_alt,
                    _ => Icons.remove_circle_outline,
                  }),
                  subtitle: Text(
                    [
                      if (e.createdAt.length >= 10)
                        dateLabel(e.createdAt.substring(0, 10)),
                      if (e.note.isNotEmpty) e.note,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Money(e.amount, size: 14),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
