// Flutter 3.50 deprecates its bundled Material exports; keep the SDK widgets.
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';

import '../services/app_lock.dart';
import 'erp_theme.dart';
import 'erp_widgets.dart';
import 'help.dart';
import 'lock_screen.dart';
import 'shell.dart';
import 'ui_kit.dart';

const appLockHelp = [
  HelpItem(
    '',
    'قفل التطبيق يطلب رمزًا من 4 إلى 6 أرقام عند فتح LorkERP، وعند الرجوع إليه بعد المدة التي تختارها. البصمة اختيارية، والرمز يعمل دائمًا.',
  ),
  HelpItem(
    'إن نسيت الرمز',
    'لا توجد طريقة لاسترجاعه: يُحفظ مشفّرًا على الهاتف فقط. الحل مسح بيانات التطبيق من إعدادات الهاتف، ثم استعادة آخر نسخة احتياطية. لذلك فعّل النسخ الاحتياطي إلى Google Drive أو احفظ نسخة في ملف.',
  ),
];

String timeoutLabel(int s) => switch (s) {
  30 => '30 ثانية',
  60 => 'دقيقة',
  300 => '5 دقائق',
  900 => '15 دقيقة',
  _ => '$s ثانية',
};

/// Settings ← «قفل التطبيق».
class AppLockPage extends StatefulWidget {
  const AppLockPage({super.key, required this.lock});
  final AppLock lock;
  @override
  State<AppLockPage> createState() => _AppLockPageState();
}

class _AppLockPageState extends State<AppLockPage> {
  bool? _bioAvailable;

  AppLock get lock => widget.lock;

  @override
  void initState() {
    super.initState();
    lock.biometricAvailable().then((v) {
      if (mounted) setState(() => _bioAvailable = v);
    });
  }

  /// A new PIN typed twice; null when cancelled or different.
  Future<String?> _newPin() async {
    final first = await askPin(
      context,
      title: 'رمز القفل الجديد',
      subtitle: 'اختر رمزًا من 4 إلى 6 أرقام.',
    );
    if (first == null || !mounted) return null;
    final again = await askPin(
      context,
      title: 'تأكيد الرمز',
      subtitle: 'اكتب الرمز نفسه مرة أخرى.',
      length: first.length,
    );
    if (again == null || !mounted) return null;
    if (again != first) {
      showToast(context, 'الرمزان مختلفان؛ لم يتغير شيء', ToastType.error);
      return null;
    }
    return first;
  }

  Future<bool> _askCurrent() async {
    final pin = await askPin(
      context,
      title: 'الرمز الحالي',
      subtitle: 'اكتب رمز القفل الحالي.',
      length: lock.length,
    );
    if (pin == null || !mounted) return false;
    if (!lock.matches(pin)) {
      showToast(context, 'الرمز غير صحيح', ToastType.error);
      return false;
    }
    return true;
  }

  Future<void> _enable() async {
    final ok = await confirmDialog(
      context,
      icon: Icons.lock_outline,
      title: 'تفعيل قفل التطبيق؟',
      body:
          'إن نسيت الرمز فلا طريقة لاسترجاعه: الحل مسح بيانات التطبيق واستعادة نسخة احتياطية. تأكد أن لديك نسخة احتياطية حديثة.',
      confirmLabel: 'متابعة',
    );
    if (!ok || !mounted) return;
    final pin = await _newPin();
    if (pin == null || !mounted) return;
    await lock.setPin(pin);
    if (mounted) showToast(context, 'فُعّل قفل التطبيق', ToastType.success);
  }

  Future<void> _change() async {
    if (!await _askCurrent()) return;
    final pin = await _newPin();
    if (pin == null || !mounted) return;
    await lock.setPin(pin);
    if (mounted) showToast(context, 'تغيّر رمز القفل', ToastType.success);
  }

  Future<void> _disable() async {
    if (!await _askCurrent()) return;
    await lock.disable();
    if (mounted) showToast(context, 'أُلغي قفل التطبيق', ToastType.success);
  }

  Future<void> _pickTimeout() async {
    final picked = await showAppSheet<int>(
      context,
      (ctx) => AppSheet(
        title: 'القفل بعد الخروج من التطبيق',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final t in AppLock.timeouts)
              ChoiceTile(
                icon: t == lock.timeout ? Icons.check : Icons.timer_outlined,
                label: timeoutLabel(t),
                selected: t == lock.timeout,
                onTap: () => Navigator.pop(ctx, t),
              ),
          ],
        ),
      ),
    );
    if (picked != null) await lock.setTimeout(picked);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Tw.paper,
    body: SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: lock,
        builder:
            (context, _) => ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                ScreenHeader(title: 'قفل التطبيق', help: () => appLockHelp),
                Padding(
                  padding: Ds.pagePadding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      GroupList(
                        children: [
                          ListRow(
                            title: 'قفل برمز',
                            leading: IconChip(Icons.lock_outline),
                            subtitle: Text(
                              lock.enabled
                                  ? 'مفعّل · ${lock.length} أرقام'
                                  : 'غير مفعّل',
                            ),
                            trailing: Switch(
                              value: lock.enabled,
                              onChanged: (v) => v ? _enable() : _disable(),
                            ),
                          ),
                          if (lock.enabled) ...[
                            ListRow(
                              title: 'تغيير الرمز',
                              leading: IconChip(Icons.password),
                              trailing: const RowChevron(),
                              onTap: _change,
                            ),
                            ListRow(
                              title: 'البصمة',
                              leading: IconChip(Icons.fingerprint),
                              subtitle: Text(
                                _bioAvailable == false
                                    ? 'لا توجد بصمة مسجّلة على الهاتف'
                                    : 'فتح التطبيق بالبصمة بدل الرمز',
                              ),
                              trailing: Switch(
                                value: lock.biometric,
                                onChanged:
                                    _bioAvailable == true
                                        ? (v) => lock.setBiometric(v)
                                        : null,
                              ),
                            ),
                            ListRow(
                              title: 'القفل بعد',
                              leading: IconChip(Icons.timer_outlined),
                              subtitle: Text(
                                '${timeoutLabel(lock.timeout)} خارج التطبيق',
                              ),
                              trailing: const RowChevron(),
                              onTap: _pickTimeout,
                            ),
                            ListRow(
                              title: 'اقفل الآن',
                              leading: IconChip(Icons.lock_clock_outlined),
                              trailing: const RowChevron(),
                              onTap: lock.lockNow,
                            ),
                          ],
                        ],
                      ),
                      const Caption(
                        'الرمز يُحفظ مشفّرًا على الهاتف فقط. إن نسيته فالحل مسح بيانات التطبيق واستعادة نسخة احتياطية.',
                      ),
                    ],
                  ),
                ),
              ],
            ),
      ),
    ),
  );
}
