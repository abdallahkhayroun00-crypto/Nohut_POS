import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/dish_options.dart';
import 'package:nohut_falafel_desktop/product_customization.dart';

void main() {
  test('Dürüm names, heat in the note, choices without doubles', () {
    expect([isWrap('Falafel Dürüm'), isWrap('DÜRÜM'), isWrap('Ayran'), isWrap('Özel', 'wrap')], [true, true, false, true]);
    expect(spiceOf('Az acılı · bol limon'), 'Az acılı');
    expect(noteWithoutSpice('Az acılı · bol limon'), 'bol limon');
    expect(noteWithSpice('Az acılı · bol limon', 'Çok acılı'), 'Çok acılı · bol limon');
    expect(noteWithSpice('Az acılı', null), '');
    expect(noteWithSpice('acısız olsun lütfen', null), 'acısız olsun lütfen');
    final c = ingredientChoices('Falafel Dürüm', 'Humus, marul, domates, tarator sosu, patates');
    expect(c.take(7), wrapRemovals);
    expect(c.skip(7), ['Humus', 'Patates']);
  });

  test('pieces: one, the other, all; equal ones share a line', () {
    final u = UnitChoices(3, UnitChoice.new);
    expect(u.at, 0);
    u.setRemoved('Nane', true);
    u.at = null;
    expect(u.removedNow('Nane'), false);
    u.setSpice('Az acılı');
    expect([for (final g in u.groups) (g.qty, g.choice.fullNote, g.choice.allRemoved.join())], [(1, 'Az acılı', 'Nane'), (2, 'Az acılı', '')]);
    u.setRemoved('Nane', true);
    expect(u.groups.single.qty, 3);
  });

  test('half a portion and a product discount are read from the note', () {
    expect(PriceNote.of('Yarım porsiyon · İndirim %20 · bol limon').full, 'Yarım porsiyon · İndirim %20 · bol limon');
    expect(PriceNote.of('Yarım porsiyon').delta(32500), -16250);
    expect(PriceNote.of('Yarım porsiyon').delta(14505), -7252); // 72,53 stays payable
    expect(PriceNote.of('İndirim %100').delta(9999), -9999);
    expect(PriceNote.of('Yarım porsiyon · İndirim %50').delta(20000), -15000);
    expect([for (final n in ['', 'yarım olsun', 'İndirim %0', 'İndirim %200']) PriceNote.of(n).changesPrice], [false, false, false, false]);
    expect(priceOfNote('Az acılı · İndirim %10 · x').cut, 10);
    final u = UnitChoices(2, UnitChoice.new)..setHalf(true);
    expect([for (final g in u.groups) (g.qty, g.choice.fullNote)], [(1, 'Yarım porsiyon'), (1, '')]);
  });

  testWidgets('POS: half a Falafel portion costs half and says so', (t) async {
    Map<String, dynamic>? saved;
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(child: const Text('aç'), onPressed: () async =>
      saved = await customizeLineDialog(c, {'name': 'Falafel Porsiyon', 'qty': 1, 'price': 200, 'note': 'sıcak', 'removed': <String>[]})))));
    await t.tap(find.text('aç'));
    await t.pumpAndSettle();
    for (final f in [find.byKey(const ValueKey('half')), find.text('Kaydet')]) {
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pumpAndSettle();
    }
    expect((saved!['price'], saved!['note'], saved!['basePrice']), (100, 'Yarım porsiyon · sıcak', 200));
  });

  testWidgets('POS: chosen removals and heat are saved on the line', (t) async {
    Map<String, dynamic>? saved;
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(child: const Text('aç'), onPressed: () async =>
      saved = await customizeLineDialog(c, {'name': 'Falafel Dürüm', 'qty': 1, 'price': 140, 'note': 'bol limon', 'removed': <String>[]})))));
    await t.tap(find.text('aç'));
    await t.pumpAndSettle();
    for (final f in [find.text('Nane'), find.text('Turşu'), find.byKey(const ValueKey('spice-Çok acılı')), find.text('Kaydet')]) {
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pumpAndSettle();
    }
    expect(saved!['removed'], ['Nane', 'Turşu']);
    expect(saved!['note'], 'Çok acılı · bol limon');
  });
}
