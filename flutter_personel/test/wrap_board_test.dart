// Every Dürüm of the cart on one page (owner 2026-12-24).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/models.dart';
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/wrap_board.dart';

import 'visual/render_harness.dart';

CartEntry _wrap(int id, String name, {int qty = 1, String note = '', List<String> removed = const []}) =>
    CartEntry({'id': id, 'name': name, 'price': 160.0, 'category': 'wrap'}, qty: qty, note: note, removed: removed);

void main() {
  setUpAll(loadNohutFonts);

  for (final (name, size) in [('phone', const Size(412, 1180)), ('tablet', const Size(1100, 900))]) {
    testWidgets('$name: six wraps, each with its own removals, one tap each', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final menu = CartEntry({'id': -5, 'name': 'Öğrenci Menüsü', 'price': 180.0, 'components': [
        {'slot': 0, 'productId': 1, 'name': 'Falafel Dürüm', 'price': 160.0}, {'slot': 1, 'productId': 2, 'name': 'Ayran', 'price': 40.0}]});
      final cart = [_wrap(1, 'Duble Falafel Dürüm', qty: 2), _wrap(2, 'Patatesli Falafel Dürüm', qty: 2, note: 'Yarım porsiyon · bol limon', removed: ['Soğan']),
        CartEntry({'id': 9, 'name': 'Çay', 'price': 20.0}, qty: 3), menu];
      expect(wrapsIn(cart), 5);
      List<CartEntry>? out;
      await t.pumpWidget(RepaintBoundary(key: shotKey, child: LangApp(theme: NohutStyle.theme, home: Builder(builder: (c) => TextButton(
        onPressed: () async => out = await openWrapBoard(c, cart), child: const Text('aç'))))));
      await t.tap(find.text('aç'));
      await t.pumpAndSettle();
      Future<void> tap(String key) async {
        await t.ensureVisible(find.byKey(ValueKey(key)));
        await t.tap(find.byKey(ValueKey(key)));
        await t.pumpAndSettle();
      }
      for (final k in ['board-all-Turşu', 'board-0-Nane', 'board-1-Domates', 'board-1-heat', 'board-2-heat', 'board-2-heat', 'board-copy-3', 'board-4-Turşu']) { await tap(k); }
      await shot(t, 'wrap-board-$name');
      await tap('board-save');
      expect([for (final e in out!) (e.name, e.qty, e.removed.join(','), e.note)], [
        ('Duble Falafel Dürüm', 1, 'Turşu,Nane', ''),
        ('Duble Falafel Dürüm', 1, 'Turşu,Domates', 'Acısız'),
        // The copy takes over the heat, the price note of both stays: one line of two.
        ('Patatesli Falafel Dürüm', 2, 'Soğan,Turşu', 'Az acılı · Yarım porsiyon · bol limon'),
        ('Çay', 3, '', ''),
        ('Öğrenci Menüsü', 1, '', ''),
      ]);
      expect(out!.last.parts.first['removed'], isEmpty, reason: 'taken off again for this one');
      expect(out!.fold<int>(0, (n, e) => n + e.totalCents), cart.fold<int>(0, (n, e) => n + e.totalCents));
      expect((cart.first.qty, cart.first.removed.length), (2, 0), reason: 'the old cart is not touched');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('closing without saving changes nothing', (t) async {
    List<CartEntry>? out = [];
    await t.pumpWidget(LangApp(theme: NohutStyle.theme, home: Builder(builder: (c) => TextButton(
      onPressed: () async => out = await openWrapBoard(c, [_wrap(1, 'Falafel Dürüm', qty: 2)]), child: const Text('aç')))));
    await t.tap(find.text('aç'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('board-0-Nane')));
    await t.tap(find.byType(CloseButton));
    await t.pumpAndSettle();
    expect(out, isNull);
  });
}
