// Windows opening PIN: set once on the PC, throttled, changeable, offline.
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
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

  Future<void> tapPin(WidgetTester t, String pin) async {
    for (final d in pin.split('')) {
      await t.tap(find.byKey(ValueKey('pin-$d')));
      await t.pump();
    }
    await t.pumpAndSettle();
  }

  testWidgets('screen: create in two steps, then unlock the child', (t) async {
    await t.pumpWidget(MaterialApp(home: WindowsPinGate(lock: lock, child: const Text('POS'))));
    expect(find.text('PIN oluşturun'), findsOneWidget);
    await tapPin(t, '1111');
    expect(find.text('Aynı rakamlardan oluşan PIN seçilemez.'), findsOneWidget);
    await tapPin(t, '1676');
    expect(find.text('PIN’i tekrar girin'), findsOneWidget);
    expect(lock.isSet, isFalse);
    await tapPin(t, '1677');
    expect(find.text('İki PIN aynı değil. Baştan seçin.'), findsOneWidget);
    expect(find.text('PIN oluşturun'), findsOneWidget);
    await tapPin(t, '1676');
    await tapPin(t, '1676');
    expect(find.text('POS'), findsOneWidget);
    expect(lock.isSet, isTrue);
  });

  testWidgets('screen: the fourth digit opens; a wrong PIN stays locked; Sil and the keyboard work', (t) async {
    await lock.setInitial('1676');
    await t.pumpWidget(MaterialApp(home: WindowsPinGate(lock: lock, child: const Text('POS'))));
    await tapPin(t, '9999');
    expect(find.text('PIN yanlış. Yeniden deneyin.'), findsOneWidget);
    expect(find.text('POS'), findsNothing);
    await tapPin(t, '169');
    await t.tap(find.byKey(const ValueKey('pin-delete')));
    await t.pump();
    // A tap on a button must not take the keyboard away.
    await t.sendKeyEvent(LogicalKeyboardKey.numpad7, character: '7');
    await t.pump();
    expect(find.text('POS'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.digit6, character: '6');
    await t.pumpAndSettle();
    expect(find.text('POS'), findsOneWidget);
  });

  testWidgets('screen: after five wrong tries it counts down and then opens again', (t) async {
    await lock.setInitial('1676');
    await t.pumpWidget(MaterialApp(home: WindowsPinGate(lock: lock, child: const Text('POS'))));
    for (var i = 0; i < 5; i++) {
      await tapPin(t, '9999');
    }
    expect(find.textContaining('Çok fazla hatalı deneme.'), findsOneWidget);
    await tapPin(t, '1676');
    expect(find.text('POS'), findsNothing);
    now = now.add(const Duration(seconds: 30));
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('31 sn sonra'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('Çok fazla'), findsNothing);
    await tapPin(t, '1676');
    expect(find.text('POS'), findsOneWidget);
  });

  testWidgets('screen fits every window', (t) async {
    await lock.setInitial('1676');
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final out = Platform.environment['NOHUT_RENDER_DIR'];
    if (out != null) {
      await t.runAsync(() async {
        for (final (family, files) in [(NohutBrand.bodyFont, ['Barlow-Regular', 'Barlow-Bold']), (NohutBrand.headingFont, ['BreeSerif-Regular'])]) {
          final l = FontLoader(family);
          for (final f in files) { l.addFont(rootBundle.load('assets/brand/fonts/$f.ttf')); }
          await l.load();
        }
        await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      });
    }
    final boundary = GlobalKey();
    for (final (name, size) in const [('full', Size(1536, 888)), ('laptop', Size(1280, 640)), ('small', Size(700, 560))]) {
      t.view.physicalSize = size;
      await t.pumpWidget(RepaintBoundary(key: boundary, child: MaterialApp(debugShowCheckedModeBanner: false, theme: NohutBrand.theme(),
        home: WindowsPinGate(key: ValueKey(name), lock: lock, child: const Text('POS')))));
      await t.runAsync(() => precacheImage(const AssetImage('assets/brand/nohut-logo.webp'), boundary.currentContext!));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('pin-clock')), size.width >= 860 ? findsOneWidget : findsNothing);
      await tapPin(t, name == 'laptop' ? '9999' : '16');
      expect(t.takeException(), isNull);
      if (out != null) {
        await t.runAsync(() async {
          final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          final png = await image.toByteData(format: ImageByteFormat.png);
          File('$out/pin-$name.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
    }
  });
}
