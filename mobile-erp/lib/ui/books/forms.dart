// Flutter 3.50 deprecates its bundled Material exports; keep the SDK widgets.
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';

import '../../accounting/books.dart';
import '../../accounting/chart.dart';
import '../../accounting/currencies.dart';
import '../../accounting/ledger.dart';
import '../../accounting/money.dart';
import '../../app_services.dart';
import '../erp_widgets.dart';
import '../ui_kit.dart';
import 'books_kit.dart';

/// The sheets that post the everyday operations: «سند قبض», «سند صرف»,
/// «تحويل بين الصناديق», «مصروف» and «صندوق جديد».

enum VoucherMode { receipt, payment }

Future<void> showVoucherSheet(
  BuildContext context,
  VoucherMode mode, {
  int? fundId,
}) => showAppSheet<void>(
  context,
  (_) => _VoucherSheet(mode: mode, fundId: fundId),
);

class _VoucherSheet extends StatefulWidget {
  const _VoucherSheet({required this.mode, this.fundId});
  final VoucherMode mode;
  final int? fundId;
  @override
  State<_VoucherSheet> createState() => _VoucherSheetState();
}

class _VoucherSheetState extends State<_VoucherSheet> {
  final _amount = TextEditingController();
  final _rate = TextEditingController();
  final _memo = TextEditingController();
  String _date = Ledger.today();
  String _base = 'USD';
  FundInfo? _fund;
  Account? _other;
  bool _busy = false;

  bool get _receipt => widget.mode == VoucherMode.receipt;

  @override
  void initState() {
    super.initState();
    _initFund();
  }

  Future<void> _initFund() async {
    final s = AppScope.read(context);
    final fund = await defaultFund(s, preferred: widget.fundId);
    final base = await s.ledger.baseCurrency();
    if (!mounted) return;
    setState(() {
      _fund = fund;
      _base = base;
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _rate.dispose();
    _memo.dispose();
    super.dispose();
  }

  Future<void> _pickFund() async {
    final a = await pickFund(
      context,
      selectedId: _fund?.account.id,
      foreign: true,
    );
    if (a == null || !mounted) return;
    final info = await AppScope.read(context).books.fundInfo(a.id);
    if (mounted) setState(() => _fund = info);
  }

  Future<void> _pickOther() async {
    final fundId = _fund?.account.id;
    final a = await pickAccount(
      context,
      title: _receipt ? 'مقبوض من حساب' : 'مدفوع إلى حساب',
      selectedId: _other?.id,
      where:
          (a) =>
              a.id != fundId &&
              (_receipt
                  ? a.type != AccountType.expense
                  : a.type != AccountType.revenue),
    );
    if (a != null) setState(() => _other = a);
  }

  Future<void> _save() async {
    final amount = AmountField.cents(_amount);
    if (amount == null || amount <= 0) {
      showToast(context, 'اكتب المبلغ', ToastType.warning);
      return;
    }
    if (_fund == null || _other == null) {
      showToast(
        context,
        _fund == null ? 'اختر الصندوق' : 'اختر الحساب المقابل',
        ToastType.warning,
      );
      return;
    }
    final rate = parseRate(_rate.text);
    if (_fund!.foreign && _receipt && rate == null) {
      showToast(context, 'اكتب سعر الصرف', ToastType.warning);
      return;
    }
    final memo =
        _memo.text.trim().isEmpty
            ? '${_receipt ? 'قبض من' : 'صرف إلى'} ${_other!.name}'
            : _memo.text.trim();
    setState(() => _busy = true);
    final ok = await runPosting(
      context,
      (s) =>
          _receipt
              ? s.books.receipt(
                fundId: _fund!.account.id,
                fromAccountId: _other!.id,
                amount: amount,
                date: _date,
                memo: memo,
                rate: _fund!.foreign ? rate : null,
              )
              : s.books.payment(
                fundId: _fund!.account.id,
                toAccountId: _other!.id,
                amount: amount,
                date: _date,
                memo: memo,
              ),
      done: _receipt ? 'سُجّل سند القبض' : 'سُجّل سند الصرف',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final fund = _fund;
    final foreign = fund?.foreign ?? false;
    return AppSheet(
      title: _receipt ? 'سند قبض' : 'سند صرف',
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
            foreign ? 'المبلغ بـ${currencyName(fund!.currency)}' : 'المبلغ',
            first: true,
          ),
          AmountField(
            controller: _amount,
            autofocus: true,
            onChanged: (_) => setState(() {}),
          ),
          if (foreign)
            FxFields(
              fund: fund!,
              base: _base,
              inflow: _receipt,
              rate: _rate,
              amount: AmountField.cents(_amount),
              onChanged: () => setState(() {}),
            ),
          const SheetLabel('التفاصيل'),
          FormRows(
            children: [
              FormRow(
                _receipt ? 'إلى الصندوق' : 'من الصندوق',
                PickerValue(
                  text: fund?.account.name ?? 'اختر',
                  placeholder: fund == null,
                  onTap: _pickFund,
                ),
              ),
              FormRow(
                _receipt ? 'مقبوض من' : 'مدفوع إلى',
                PickerValue(
                  text: _other?.name ?? 'اختر الحساب',
                  placeholder: _other == null,
                  onTap: _pickOther,
                ),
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
          const SizedBox(height: 10),
          Caption(
            _receipt
                ? 'يُسجَّل قيد: من حـ/ الصندوق إلى حـ/ المقبوض منه (إيراد، زبون، رأس مال…).'
                : 'يُسجَّل قيد: من حـ/ المدفوع إليه (مورد، مسحوبات، ذمة…) إلى حـ/ الصندوق.',
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- transfer

Future<void> showTransferSheet(BuildContext context, {int? fromId}) =>
    showAppSheet<void>(context, (_) => _TransferSheet(fromId: fromId));

class _TransferSheet extends StatefulWidget {
  const _TransferSheet({this.fromId});
  final int? fromId;
  @override
  State<_TransferSheet> createState() => _TransferSheetState();
}

class _TransferSheetState extends State<_TransferSheet> {
  final _amount = TextEditingController();
  final _received = TextEditingController();
  final _fee = TextEditingController();
  final _memo = TextEditingController();
  String _date = Ledger.today();
  List<FundInfo> _funds = const [];
  String _base = 'USD';
  int? _from;
  int? _to;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = AppScope.read(context);
    final funds = await s.books.fundInfos();
    final base = await s.ledger.baseCurrency();
    if (!mounted) return;
    setState(() {
      _funds = funds;
      _base = base;
      _from =
          widget.fromId ??
          (funds.where((f) => f.main).firstOrNull ?? funds.firstOrNull)
              ?.account
              .id;
      final others = funds.where(
        (f) => f.account.id != _from && f.currency == _byId(_from)?.currency,
      );
      _to = others.isEmpty ? null : others.first.account.id;
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _received.dispose();
    _fee.dispose();
    _memo.dispose();
    super.dispose();
  }

  FundInfo? _byId(int? id) =>
      _funds.where((f) => f.account.id == id).firstOrNull;

  String _cur(FundInfo? f) => f == null || !f.foreign ? _base : f.currency;

  /// Funds of different currencies: an exchange, the other side typed.
  bool get _exchange {
    final a = _byId(_from), b = _byId(_to);
    return a != null && b != null && a.currency != b.currency;
  }

  Future<void> _save() async {
    final amount = AmountField.cents(_amount);
    final fee = _fee.text.trim().isEmpty ? 0 : AmountField.cents(_fee);
    if (amount == null || amount <= 0 || fee == null || fee < 0) {
      showToast(context, 'اكتب المبلغ', ToastType.warning);
      return;
    }
    if (_from == null || _to == null) {
      showToast(context, 'تحتاج صندوقين على الأقل للتحويل', ToastType.warning);
      return;
    }
    final received = _exchange ? AmountField.cents(_received) : null;
    if (_exchange && (received == null || received <= 0)) {
      showToast(context, 'اكتب المبلغ الذي يصل', ToastType.warning);
      return;
    }
    setState(() => _busy = true);
    final ok = await runPosting(
      context,
      (s) => s.books.transfer(
        fromId: _from!,
        toId: _to!,
        amount: amount,
        toAmount: received,
        fee: fee,
        date: _date,
        memo: _memo.text,
      ),
      done: _exchange ? 'تم صرف العملة' : 'تم التحويل',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final from = _byId(_from);
    final to = _byId(_to);
    final amount = AmountField.cents(_amount) ?? 0;
    final received = AmountField.cents(_received) ?? 0;
    return AppSheet(
      title: _exchange ? 'صرف عملة بين الصناديق' : 'تحويل بين الصناديق',
      footer: ErpButton(
        label: _exchange ? 'صرف' : 'تحويل',
        icon: _exchange ? Icons.currency_exchange : Icons.swap_horiz,
        loading: _busy,
        onPressed: _save,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetLabel(
            from != null && from.foreign
                ? 'المبلغ المحوَّل بـ${currencyName(from.currency)}'
                : 'المبلغ المحوَّل',
            first: true,
          ),
          AmountField(
            controller: _amount,
            autofocus: true,
            onChanged: (_) => setState(() {}),
          ),
          const SheetLabel('الصناديق'),
          FormRows(
            children: [
              FormRow(
                'من',
                PickerValue(
                  text: from?.account.name ?? 'اختر',
                  placeholder: from == null,
                  onTap: () async {
                    final a = await pickFund(
                      context,
                      title: 'من الصندوق',
                      selectedId: _from,
                      foreign: true,
                    );
                    if (a == null) return;
                    setState(() {
                      _from = a.id;
                      if (_to == a.id) _to = null;
                    });
                  },
                ),
              ),
              FormRow(
                'إلى',
                PickerValue(
                  text: to?.account.name ?? 'اختر',
                  placeholder: to == null,
                  onTap: () async {
                    final a = await pickFund(
                      context,
                      title: 'إلى الصندوق',
                      selectedId: _to,
                      foreign: true,
                      exclude: _from,
                    );
                    if (a != null) setState(() => _to = a.id);
                  },
                ),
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
          if (from != null)
            Caption(
              'رصيد «${from.account.name}»: ${from.foreign ? fxText(from.fxBalance, from.currency) : formatCents(from.balance)}',
            ),
          if (_exchange) ...[
            SheetLabel('المبلغ الذي يصل بـ${currencyName(_cur(to))}'),
            AmountField(
              controller: _received,
              onChanged: (_) => setState(() {}),
            ),
            Caption(
              amount > 0 && received > 0
                  ? 'السعر: ${received >= amount ? rateText(received / amount, _cur(to), _cur(from)) : rateText(amount / received, _cur(from), _cur(to))}. فرق التصريف عن تكلفة المبلغ يُقيَّد ربحًا أو خسارة في «فرق التصريف».'
                  : 'صرف عملة: اكتب ما يصل إلى الصندوق الآخر بعملته. فرق التصريف عن تكلفة المبلغ يُقيَّد ربحًا أو خسارة.',
            ),
          ],
          SheetLabel(
            'عمولة التحويل (اختياري${from != null && from.foreign ? '، بـ${from.currency}' : ''})',
          ),
          AmountField(controller: _fee, hint: '0.00'),
          const SizedBox(height: 6),
          const Caption(
            'تُخصم العمولة من الصندوق المحوَّل منه وتُسجَّل في «عمولات ومصاريف التحويل».',
          ),
          const SheetLabel('البيان'),
          MemoField(controller: _memo, hint: 'اختياري'),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------- expense

Future<void> showExpenseSheet(BuildContext context, {int? categoryId}) =>
    showAppSheet<void>(context, (_) => _ExpenseSheet(categoryId: categoryId));

class _ExpenseSheet extends StatefulWidget {
  const _ExpenseSheet({this.categoryId});
  final int? categoryId;
  @override
  State<_ExpenseSheet> createState() => _ExpenseSheetState();
}

class _ExpenseSheetState extends State<_ExpenseSheet> {
  final _amount = TextEditingController();
  final _memo = TextEditingController();
  String _date = Ledger.today();
  String _base = 'USD';
  Account? _category;
  FundInfo? _fund;
  Account? _payable;
  bool _onCredit = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final s = AppScope.read(context);
    final fund = await defaultFund(s);
    final cats = await s.books.expenseCategories();
    final base = await s.ledger.baseCurrency();
    if (!mounted) return;
    setState(() {
      _fund = fund;
      _base = base;
      _category = cats.where((c) => c.id == widget.categoryId).firstOrNull;
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _memo.dispose();
    super.dispose();
  }

  bool get _foreign => !_onCredit && (_fund?.foreign ?? false);

  Future<void> _save() async {
    final amount = AmountField.cents(_amount);
    if (amount == null || amount <= 0) {
      showToast(context, 'اكتب المبلغ', ToastType.warning);
      return;
    }
    if (_category == null) {
      showToast(context, 'اختر بند المصروف', ToastType.warning);
      return;
    }
    if (_onCredit ? _payable == null : _fund == null) {
      showToast(
        context,
        _onCredit ? 'اختر المورد / الدائن' : 'اختر الصندوق',
        ToastType.warning,
      );
      return;
    }
    setState(() => _busy = true);
    final ok = await runPosting(
      context,
      (s) => s.books.expense(
        categoryId: _category!.id,
        amount: amount,
        fundId: _onCredit ? null : _fund!.account.id,
        payableId: _onCredit ? _payable!.id : null,
        date: _date,
        memo: _memo.text.trim(),
      ),
      done: 'سُجّل المصروف',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'مصروف جديد',
    footer: ErpButton(
      label: 'تسجيل المصروف',
      icon: Icons.check,
      loading: _busy,
      onPressed: _save,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetLabel(
          _foreign ? 'المبلغ بـ${currencyName(_fund!.currency)}' : 'المبلغ',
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
            inflow: false,
            amount: AmountField.cents(_amount),
          ),
        const SheetLabel('التفاصيل'),
        FormRows(
          children: [
            FormRow(
              'البند',
              PickerValue(
                text: _category?.name ?? 'اختر البند',
                placeholder: _category == null,
                onTap: () async {
                  final a = await pickAccount(
                    context,
                    title: 'بند المصروف',
                    selectedId: _category?.id,
                    where: (a) => a.type == AccountType.expense,
                  );
                  if (a != null) setState(() => _category = a);
                },
              ),
            ),
            FormRow(
              'الدفع',
              SizedBox(
                width: 190,
                child: SegmentedChoice(
                  options: const ['نقدًا', 'بالآجل'],
                  selected: _onCredit ? 1 : 0,
                  onChanged: (i) => setState(() => _onCredit = i == 1),
                ),
              ),
            ),
            if (!_onCredit)
              FormRow(
                'من الصندوق',
                PickerValue(
                  text: _fund?.account.name ?? 'اختر',
                  placeholder: _fund == null,
                  onTap: () async {
                    final a = await pickFund(
                      context,
                      selectedId: _fund?.account.id,
                      foreign: true,
                    );
                    if (a == null || !context.mounted) return;
                    final info = await AppScope.read(
                      context,
                    ).books.fundInfo(a.id);
                    if (mounted) setState(() => _fund = info);
                  },
                ),
              )
            else
              FormRow(
                'على حساب',
                PickerValue(
                  text: _payable?.name ?? 'اختر الدائن',
                  placeholder: _payable == null,
                  onTap: () async {
                    final a = await pickAccount(
                      context,
                      title: 'المورد / الدائن',
                      selectedId: _payable?.id,
                      where: (a) => a.type == AccountType.liability,
                    );
                    if (a != null) setState(() => _payable = a);
                  },
                ),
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
        MemoField(controller: _memo, hint: 'اختياري (يُستعمل اسم البند)'),
      ],
    ),
  );
}

// ---------------------------------------------------------------- new fund

Future<void> showNewFundSheet(BuildContext context) =>
    showAppSheet<void>(context, (_) => const _NewFundSheet());

class _NewFundSheet extends StatefulWidget {
  const _NewFundSheet();
  @override
  State<_NewFundSheet> createState() => _NewFundSheetState();
}

class _NewFundSheetState extends State<_NewFundSheet> {
  final _name = TextEditingController();
  final _opening = TextEditingController();
  final _rate = TextEditingController();
  final _note = TextEditingController();
  final _number = TextEditingController();
  final _country = TextEditingController();
  final _region = TextEditingController();
  String _date = Ledger.today();
  String _base = 'USD';

  /// Empty = the books' currency.
  String _currency = '';
  bool _details = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    AppScope.read(context).ledger.baseCurrency().then((b) {
      if (mounted) setState(() => _base = b);
    });
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _opening,
      _rate,
      _note,
      _number,
      _country,
      _region,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      showToast(context, 'اكتب اسم الصندوق', ToastType.warning);
      return;
    }
    final opening =
        _opening.text.trim().isEmpty ? 0 : AmountField.cents(_opening);
    if (opening == null || opening < 0) {
      showToast(context, 'الرصيد الافتتاحي غير صحيح', ToastType.warning);
      return;
    }
    final rate = parseRate(_rate.text);
    if (_currency.isNotEmpty && opening > 0 && rate == null) {
      showToast(context, 'اكتب سعر الصرف للرصيد', ToastType.warning);
      return;
    }
    setState(() => _busy = true);
    final ok = await runPosting(
      context,
      (s) => s.books.createFund(
        name,
        opening: opening,
        date: _date,
        note: _note.text.trim(),
        currency: _currency,
        rate: rate,
        number: _number.text,
        country: _country.text,
        region: _region.text,
      ),
      done: 'أُضيف الصندوق',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'صندوق جديد',
    footer: ErpButton(
      label: 'إضافة الصندوق',
      icon: Icons.add,
      loading: _busy,
      onPressed: _save,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetLabel('الاسم', first: true),
        ErpTextField(
          controller: _name,
          hint: 'مثال: صندوق المكتب، بنك، محفظة شام كاش',
        ),
        const SheetLabel('العملة'),
        FormRows(
          children: [
            FormRow(
              'عملة الصندوق',
              PickerValue(
                text: currencyLabel(_currency.isEmpty ? _base : _currency),
                onTap: () async {
                  final c = await pickCurrency(
                    context,
                    selected: _currency.isEmpty ? _base : _currency,
                  );
                  if (c != null) {
                    setState(() => _currency = c == _base ? '' : c);
                  }
                },
              ),
            ),
          ],
        ),
        if (_currency.isNotEmpty)
          Caption(
            'صندوق بـ${currencyName(_currency)}: رصيده يُحفظ بعملته، وقيمته في الدفاتر بـ$_base حسب أسعار الصرف.',
          ),
        SheetLabel(
          _currency.isEmpty
              ? 'الرصيد الافتتاحي (اختياري)'
              : 'الرصيد الافتتاحي بـ$_currency (اختياري)',
        ),
        AmountField(controller: _opening, onChanged: (_) => setState(() {})),
        if (_currency.isNotEmpty && (AmountField.cents(_opening) ?? 0) > 0) ...[
          SheetLabel('سعر الصرف: كم $_currency مقابل ${ltr('1 $_base')}'),
          RateField(controller: _rate, onChanged: (_) => setState(() {})),
          if (parseRate(_rate.text) != null)
            Caption(
              'قيمته في الدفاتر: ${fxText(((AmountField.cents(_opening) ?? 0) / parseRate(_rate.text)!).round(), _base)}',
            ),
        ],
        const SizedBox(height: 8),
        FormRows(
          children: [
            FormRow(
              'تاريخ الرصيد',
              DateValue(
                value: _date,
                onChanged: (v) => setState(() => _date = v),
              ),
            ),
            FormRow(
              'تفاصيل (رقم، دولة، منطقة)',
              Switch(
                value: _details,
                onChanged: (v) => setState(() => _details = v),
              ),
            ),
          ],
        ),
        if (_details) ...[
          const SheetLabel('رقم الصندوق / الحساب'),
          ErpTextField(controller: _number, hint: 'اختياري', ltr: true),
          const SheetLabel('الدولة'),
          ErpTextField(controller: _country, hint: 'اختياري'),
          const SheetLabel('المنطقة'),
          ErpTextField(controller: _region, hint: 'اختياري'),
        ],
        const SheetLabel('ملاحظة'),
        MemoField(controller: _note, hint: 'اختياري'),
        const SizedBox(height: 10),
        const Caption(
          'الصندوق حساب فرعي تحت «النقدية والصناديق»، ورصيده الافتتاحي يُقيَّد مقابل «أرصدة افتتاحية».',
        ),
      ],
    ),
  );
}

/// Picks a currency of [currencies] (or types another code).
Future<String?> pickCurrency(
  BuildContext context, {
  required String selected,
  String title = 'العملة',
}) => showAppSheet<String>(
  context,
  (ctx) => AppSheet(
    title: title,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in currencies)
          ChoiceTile(
            icon: c.code == selected ? Icons.check : Icons.payments_outlined,
            label: c.name,
            selected: c.code == selected,
            tail: Text(
              '${c.code} ${c.symbol}',
              textDirection: TextDirection.ltr,
            ),
            onTap: () => Navigator.pop(ctx, c.code),
          ),
        ChoiceTile(
          icon: Icons.edit_outlined,
          label: 'عملة أخرى (اكتب رمزها)',
          onTap: () async {
            final code = await askName(
              ctx,
              'رمز العملة',
              hint: 'ثلاثة أحرف، مثل KWD',
            );
            if (code == null || !ctx.mounted) return;
            final c = code.trim().toUpperCase();
            if (!RegExp(r'^[A-Z]{3}$').hasMatch(c)) {
              showToast(ctx, 'الرمز ثلاثة أحرف لاتينية', ToastType.warning);
              return;
            }
            Navigator.pop(ctx, c);
          },
        ),
      ],
    ),
  ),
);

/// A name prompt (new account, rename, new expense category).
Future<String?> askName(
  BuildContext context,
  String title, {
  String initial = '',
  String hint = 'الاسم',
}) async {
  final c = TextEditingController(text: initial);
  final r = await showAppSheet<String>(
    context,
    (ctx) => AppSheet(
      title: title,
      footer: ErpButton(
        label: 'حفظ',
        onPressed: () => Navigator.pop(ctx, c.text.trim()),
      ),
      child: ErpTextField(controller: c, hint: hint),
    ),
  );
  disposeLater([c]);
  return r == null || r.isEmpty ? null : r;
}
