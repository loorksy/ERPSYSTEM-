import 'package:flutter_test/flutter_test.dart';
import 'package:lork_erp/services/app_lock.dart';

class _MemStore implements LockStore {
  final Map<String, String> kv = {};
  @override
  Future<String?> setting(String key) async => kv[key];
  @override
  Future<void> setSetting(String key, String? value) async {
    if (value == null) {
      kv.remove(key);
    } else {
      kv[key] = value;
    }
  }
}

void main() {
  test('the PIN is kept hashed and unlocks the app', () async {
    final store = _MemStore();
    var now = DateTime(2026, 12, 1, 10);
    final lock = AppLock(store, now: () => now);
    await lock.load();
    expect(lock.enabled, isFalse);
    expect(lock.locked, isFalse);
    expect(() => lock.setPin('12'), throwsArgumentError);
    await lock.setPin('4321');
    expect(store.kv.values.any((v) => v.contains('4321')), isFalse);
    expect(lock.length, 4);

    // A fresh start of the app is locked.
    final again = AppLock(store, now: () => now);
    await again.load();
    expect(again.locked, isTrue);
    expect(again.unlock('0000'), isFalse);
    expect(again.locked, isTrue);
    expect(again.unlock('4321'), isTrue);
    expect(again.locked, isFalse);

    // Back after the timeout: locked; before it: not.
    again.paused();
    now = now.add(const Duration(seconds: 30));
    again.resumed();
    expect(again.locked, isFalse);
    again.paused();
    now = now.add(const Duration(seconds: 61));
    again.resumed();
    expect(again.locked, isTrue);

    // Five wrong PINs: typing waits 30 seconds.
    for (var i = 0; i < 5; i++) {
      again.unlock('1111');
    }
    expect(again.blockedUntil, isNotNull);
    expect(again.unlock('4321'), isFalse);
    now = now.add(const Duration(seconds: 31));
    expect(again.unlock('4321'), isTrue);

    await again.disable();
    expect(store.kv, isEmpty);
    expect(again.locked, isFalse);
  });
}
