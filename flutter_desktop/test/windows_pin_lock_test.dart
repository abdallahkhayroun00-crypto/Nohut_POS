// Windows opening PIN: set once on the PC, throttled, changeable, offline.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/local_accounts.dart';
import 'package:nohut_falafel_desktop/windows_pin_lock.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Database db;
  late DateTime now;
  late WindowsPinLock lock;
  setUp(() {
    db = sqlite3.openInMemory();
    now = DateTime.utc(2026, 11, 29, 9);
    final auth = LocalAuth(db, clock: () => now, iterations: 1000);
    lock = WindowsPinLock(auth, clock: () => now, iterations: 1000);
  });

  test('first start sets the PIN; stored value is a salted verifier, never the PIN', () async {
    expect(lock.isSet, isFalse);
    await lock.setInitial('1234');
    expect(lock.isSet, isTrue);
    final all = db.select('SELECT key,value FROM auth_settings').map((r) => '${r['value']}').join('|');
    expect(all.contains('1234'), isFalse);
    expect(all, contains('pbkdf2-sha256'));
    expect(await lock.verify('1234'), PinResult.ok);
    expect(await lock.verify('4321'), PinResult.wrong);
    expect(() => lock.setInitial('5678'), throwsStateError);
    expect(() => WindowsPinLock(LocalAuth(sqlite3.openInMemory(), iterations: 1000)).setInitial('1111'), throwsFormatException);
    expect(() => WindowsPinLock(LocalAuth(sqlite3.openInMemory(), iterations: 1000)).setInitial('12'), throwsFormatException);
  });

  test('five wrong tries lock, persist across a restart, and clear after the wait', () async {
    await lock.setInitial('1676');
    for (var i = 0; i < 4; i++) {
      expect(await lock.verify('0000'), PinResult.wrong);
    }
    expect(await lock.verify('0000'), PinResult.locked);
    expect(await lock.verify('1676'), PinResult.locked, reason: 'even the right PIN waits');
    final reopened = WindowsPinLock(LocalAuth(db, clock: () => now, iterations: 1000), clock: () => now, iterations: 1000);
    expect(await reopened.verify('1676'), PinResult.locked);
    now = now.add(const Duration(minutes: 2));
    expect(await reopened.verify('1676'), PinResult.ok);
    expect(await reopened.verify('0000'), PinResult.wrong, reason: 'counter reset after success');
  });

  test('changing needs the current PIN and the old one stops working', () async {
    await lock.setInitial('1676');
    expect(await lock.change('0000', '2468'), PinResult.wrong);
    expect(await lock.verify('1676'), PinResult.ok);
    expect(await lock.change('1676', '2468'), PinResult.ok);
    expect(await lock.verify('1676'), PinResult.wrong);
    expect(await lock.verify('2468'), PinResult.ok);
    final audit = db.select('SELECT action,detail FROM auth_audit').map((r) => '${r['action']}${r['detail']}').join();
    expect(audit.contains('2468') || audit.contains('1676'), isFalse);
  });

  testWidgets('screen: create then unlock the child', (t) async {
    final gate = WindowsPinGate(lock: lock, child: const Text('POS'));
    await t.pumpWidget(MaterialApp(home: gate));
    expect(find.text('PIN oluşturun'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('pin-entry')), '1676');
    await t.enterText(find.byKey(const ValueKey('pin-confirm')), '1677');
    await t.tap(find.byKey(const ValueKey('pin-submit')));
    await t.pumpAndSettle();
    expect(find.text('İki PIN aynı değil.'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('pin-entry')), '1676');
    await t.enterText(find.byKey(const ValueKey('pin-confirm')), '1676');
    await t.tap(find.byKey(const ValueKey('pin-submit')));
    await t.pumpAndSettle();
    expect(find.text('POS'), findsOneWidget);
  });

  testWidgets('screen: wrong PIN stays locked, right PIN opens', (t) async {
    await lock.setInitial('1676');
    await t.pumpWidget(MaterialApp(home: WindowsPinGate(lock: lock, child: const Text('POS'))));
    await t.enterText(find.byKey(const ValueKey('pin-entry')), '9999');
    await t.tap(find.byKey(const ValueKey('pin-submit')));
    await t.pumpAndSettle();
    expect(find.text('PIN yanlış.'), findsOneWidget);
    expect(find.text('POS'), findsNothing);
    await t.enterText(find.byKey(const ValueKey('pin-entry')), '1676');
    await t.tap(find.byKey(const ValueKey('pin-submit')));
    await t.pumpAndSettle();
    expect(find.text('POS'), findsOneWidget);
  });
}
