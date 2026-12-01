import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

/// Where the lock keeps its settings (the app-wide registry kv).
abstract class LockStore {
  Future<String?> setting(String key);
  Future<void> setSetting(String key, String? value);
}

/// «قفل التطبيق» (1.1): a PIN of 4–6 digits, kept only as a salted
/// SHA-256, and optionally the fingerprint. The app locks when it opens
/// and when it comes back after [timeout] in the background.
///
/// There is no recovery: a forgotten PIN means clearing the app's data
/// (and restoring a backup), so the settings say so before it is set.
class AppLock extends ChangeNotifier {
  AppLock(this._store, {LocalAuthentication? auth, DateTime Function()? now})
    : _auth = auth,
      _now = now ?? DateTime.now;

  final LockStore _store;
  final LocalAuthentication? _auth;
  final DateTime Function() _now;

  static const _kHash = 'lock_pin_hash';
  static const _kSalt = 'lock_pin_salt';
  static const _kLen = 'lock_pin_len';
  static const _kBio = 'lock_biometric';
  static const _kTimeout = 'lock_timeout';

  /// The choices of «القفل بعد» (seconds in the background).
  static const timeouts = [30, 60, 300, 900];

  String? _hash;
  String? _salt;
  int _length = 4;
  bool _biometric = false;
  int _timeout = 60;
  bool _locked = false;
  DateTime? _pausedAt;
  int _failures = 0;
  DateTime? _blockedUntil;

  bool get enabled => _hash != null;
  bool get locked => enabled && _locked;
  bool get biometric => _biometric;
  int get timeout => _timeout;

  /// The PIN's length (the pad submits when it is reached).
  int get length => _length;

  /// While too many wrong PINs were typed: when typing is allowed again.
  DateTime? get blockedUntil {
    final b = _blockedUntil;
    return b != null && b.isAfter(_now()) ? b : null;
  }

  Future<void> load() async {
    _hash = await _store.setting(_kHash);
    _salt = await _store.setting(_kSalt);
    _length = int.tryParse(await _store.setting(_kLen) ?? '') ?? 4;
    _biometric = await _store.setting(_kBio) == '1';
    _timeout = int.tryParse(await _store.setting(_kTimeout) ?? '') ?? 60;
    if (_hash == null || _salt == null) _hash = null;
    _locked = enabled;
    notifyListeners();
  }

  static bool validPin(String pin) => RegExp(r'^\d{4,6}$').hasMatch(pin);

  static String _digest(String salt, String pin) =>
      sha256.convert(utf8.encode('$salt:$pin')).toString();

  /// Sets (or changes) the PIN and turns the lock on.
  Future<void> setPin(String pin) async {
    if (!validPin(pin)) throw ArgumentError('الرمز من 4 إلى 6 أرقام');
    final r = Random.secure();
    final salt = base64Url.encode(
      List<int>.generate(16, (_) => r.nextInt(256)),
    );
    final hash = _digest(salt, pin);
    await _store.setSetting(_kSalt, salt);
    await _store.setSetting(_kHash, hash);
    await _store.setSetting(_kLen, '${pin.length}');
    _salt = salt;
    _hash = hash;
    _length = pin.length;
    _locked = false;
    _failures = 0;
    _blockedUntil = null;
    notifyListeners();
  }

  /// Turns the lock off (the settings ask for the PIN first).
  Future<void> disable() async {
    for (final k in [_kHash, _kSalt, _kLen, _kBio]) {
      await _store.setSetting(k, null);
    }
    _hash = null;
    _salt = null;
    _biometric = false;
    _locked = false;
    notifyListeners();
  }

  /// Whether [pin] is the PIN (no unlocking, no counting).
  bool matches(String pin) =>
      enabled && _salt != null && _digest(_salt!, pin) == _hash;

  /// Unlocks with [pin]. After 5 wrong PINs typing waits 30 seconds (and
  /// longer after each further 5).
  bool unlock(String pin) {
    if (!enabled) return true;
    if (blockedUntil != null) return false;
    if (matches(pin)) {
      _failures = 0;
      _locked = false;
      notifyListeners();
      return true;
    }
    _failures++;
    if (_failures % 5 == 0) {
      _blockedUntil = _now().add(Duration(seconds: 30 * (_failures ~/ 5)));
    }
    notifyListeners();
    return false;
  }

  Future<void> setBiometric(bool on) async {
    await _store.setSetting(_kBio, on ? '1' : null);
    _biometric = on;
    notifyListeners();
  }

  Future<void> setTimeout(int seconds) async {
    await _store.setSetting(_kTimeout, '$seconds');
    _timeout = seconds;
    notifyListeners();
  }

  /// Whether the phone has a fingerprint (or face) the app can use.
  Future<bool> biometricAvailable() async {
    final a = _auth;
    if (a == null) return false;
    try {
      return await a.canCheckBiometrics &&
          (await a.getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  bool _prompting = false;

  /// Unlocks with the fingerprint when it is on; false when cancelled or
  /// unavailable (the PIN still works).
  Future<bool> unlockWithBiometric() async {
    final a = _auth;
    if (!locked || !_biometric || a == null || _prompting) return false;
    _prompting = true;
    try {
      final ok = await a.authenticate(
        localizedReason: 'افتح LorkERP',
        biometricOnly: true,
      );
      if (ok) {
        _failures = 0;
        _locked = false;
        notifyListeners();
      }
      return ok;
    } catch (_) {
      return false;
    } finally {
      _prompting = false;
    }
  }

  /// The app went to the background.
  void paused() {
    // The fingerprint prompt itself may pause the app: not a real leave.
    if (enabled && !_locked && !_prompting) _pausedAt = _now();
  }

  /// The app is back: locks when it stayed away [timeout] seconds or more.
  void resumed() {
    final at = _pausedAt;
    _pausedAt = null;
    if (!enabled || at == null) return;
    if (_now().difference(at).inSeconds >= _timeout) lockNow();
  }

  void lockNow() {
    if (!enabled || _locked) return;
    _locked = true;
    notifyListeners();
  }

  @visibleForTesting
  int get failures => _failures;
}
