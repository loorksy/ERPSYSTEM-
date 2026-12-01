// Flutter 3.50 deprecates its bundled Material exports; keep the SDK widgets.
// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_lock.dart';
import 'erp_theme.dart';
import 'erp_widgets.dart';
import 'ui_kit.dart';

/// Covers the app with [LockScreen] while [lock] is locked (the screens
/// under it keep their state).
class LockGate extends StatelessWidget {
  const LockGate({super.key, required this.lock, required this.child});
  final AppLock lock;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: lock,
    builder:
        (context, _) => Stack(
          children: [
            ExcludeSemantics(excluding: lock.locked, child: child),
            // Its own overlay: it sits above the app's navigator (the
            // tooltips of its buttons need one).
            if (lock.locked)
              Positioned.fill(
                child: Overlay(
                  initialEntries: [
                    OverlayEntry(builder: (_) => LockScreen(lock: lock)),
                  ],
                ),
              ),
          ],
        ),
  );
}

/// The PIN pad that unlocks the app (and the fingerprint when it is on).
class LockScreen extends StatefulWidget {
  const LockScreen({super.key, required this.lock});
  final AppLock lock;
  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  String _pin = '';
  String? _error;
  Timer? _tick;

  AppLock get lock => widget.lock;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && lock.blockedUntil != null) setState(() {});
    });
    if (lock.biometric) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => lock.unlockWithBiometric(),
      );
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _digit(String d) {
    if (lock.blockedUntil != null || _pin.length >= 6) return;
    setState(() {
      _pin += d;
      _error = null;
    });
    if (_pin.length == lock.length) {
      final ok = lock.unlock(_pin);
      if (!ok) {
        setState(() {
          _pin = '';
          _error =
              lock.blockedUntil != null
                  ? 'محاولات كثيرة خاطئة'
                  : 'الرمز غير صحيح';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final blocked = lock.blockedUntil;
    final wait =
        blocked == null ? 0 : blocked.difference(DateTime.now()).inSeconds + 1;
    return Material(
      color: Tw.paper,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Image.asset(
                      'assets/brand/logo.png',
                      width: 64,
                      height: 64,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'LorkERP مقفل',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: Tw.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text('أدخل رمز القفل', style: Ds.secondary),
                  const SizedBox(height: 22),
                  PinDots(count: lock.length, filled: _pin.length),
                  SizedBox(
                    height: 34,
                    child: Center(
                      child: Text(
                        blocked != null
                            ? 'انتظر $wait ثانية ثم حاول مجددًا'
                            : (_error ?? ''),
                        style: TextStyle(color: Tw.danger, fontSize: 14),
                      ),
                    ),
                  ),
                  PinPad(
                    onDigit: _digit,
                    onBackspace:
                        () => setState(() {
                          if (_pin.isNotEmpty) {
                            _pin = _pin.substring(0, _pin.length - 1);
                          }
                        }),
                    extra:
                        lock.biometric
                            ? IconButton(
                              tooltip: 'البصمة',
                              iconSize: 30,
                              onPressed: lock.unlockWithBiometric,
                              icon: Icon(Icons.fingerprint, color: Tw.accent),
                            )
                            : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The dots of a PIN being typed.
class PinDots extends StatelessWidget {
  const PinDots({super.key, required this.count, required this.filled});
  final int count;
  final int filled;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++)
          Container(
            width: 16,
            height: 16,
            margin: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i < filled ? Tw.accent : Colors.transparent,
              border: Border.all(
                color: i < filled ? Tw.accent : Tw.ink3,
                width: 2,
              ),
            ),
          ),
      ],
    ),
  );
}

/// A phone-style number pad (left to right), with an optional key at the
/// bottom left (the fingerprint).
class PinPad extends StatelessWidget {
  const PinPad({
    super.key,
    required this.onDigit,
    required this.onBackspace,
    this.extra,
  });
  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    Widget key(String d) => _PadKey(label: d, onTap: () => onDigit(d));
    Widget row(List<Widget> keys) => Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [for (final k in keys) SizedBox(width: 84, child: k)],
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          row([key('1'), key('2'), key('3')]),
          row([key('4'), key('5'), key('6')]),
          row([key('7'), key('8'), key('9')]),
          row([
            SizedBox(height: 72, child: Center(child: extra)),
            key('0'),
            SizedBox(
              height: 72,
              child: Center(
                child: IconButton(
                  tooltip: 'حذف',
                  iconSize: 26,
                  onPressed: onBackspace,
                  icon: Icon(Icons.backspace_outlined, color: Tw.ink2),
                ),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

class _PadKey extends StatelessWidget {
  const _PadKey({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(6),
    child: Material(
      color: Tw.surface,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          height: 60,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                color: Tw.ink,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Asks for a PIN on its own page (setting, changing or turning off the
/// lock). With [confirmLength] the user picks a length from 4 to 6 and
/// presses «متابعة»; otherwise it submits at [length] digits.
Future<String?> askPin(
  BuildContext context, {
  required String title,
  String subtitle = '',
  int? length,
}) => Navigator.of(context).push<String>(
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => _PinPage(title: title, subtitle: subtitle, length: length),
  ),
);

class _PinPage extends StatefulWidget {
  const _PinPage({required this.title, required this.subtitle, this.length});
  final String title;
  final String subtitle;
  final int? length;
  @override
  State<_PinPage> createState() => _PinPageState();
}

class _PinPageState extends State<_PinPage> {
  String _pin = '';

  void _digit(String d) {
    if (_pin.length >= 6) return;
    setState(() => _pin += d);
    if (widget.length != null && _pin.length == widget.length) {
      Navigator.pop(context, _pin);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Tw.paper,
    appBar: AppBar(
      backgroundColor: Tw.paper,
      elevation: 0,
      title: Text(widget.title),
    ),
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.subtitle.isNotEmpty) ...[
                  Text(
                    widget.subtitle,
                    textAlign: TextAlign.center,
                    style: Ds.secondary,
                  ),
                  const SizedBox(height: 20),
                ],
                PinDots(
                  count: widget.length ?? (_pin.length < 4 ? 4 : _pin.length),
                  filled: _pin.length,
                ),
                const SizedBox(height: 24),
                PinPad(
                  onDigit: _digit,
                  onBackspace:
                      () => setState(() {
                        if (_pin.isNotEmpty) {
                          _pin = _pin.substring(0, _pin.length - 1);
                        }
                      }),
                ),
                if (widget.length == null) ...[
                  const SizedBox(height: 12),
                  ErpButton(
                    label: 'متابعة',
                    icon: Icons.check,
                    onPressed:
                        _pin.length >= 4
                            ? () => Navigator.pop(context, _pin)
                            : null,
                  ),
                  const Caption('من 4 إلى 6 أرقام.', center: true),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
