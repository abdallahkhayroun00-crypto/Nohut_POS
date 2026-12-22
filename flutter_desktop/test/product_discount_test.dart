// Owner 2026-12-22: İndirim on the whole bill or on chosen products only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/discount_dialog.dart';
import 'package:nohut_falafel_desktop/order_actions.dart';
import 'package:nohut_falafel_desktop/operations.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';

import 'updates16_test.dart' show fixture, row;

Json bill() => newLocalOrder(state: fixture(), source: 'Masa', table: 1, cashier: 'Sentetik', productLines: [
  {...row(), 'name': 'Falafel Porsiyon', 'price': 200, 'qty': 1}, {...row(), 'name': 'Ayran', 'price': 40, 'qty': 2}]);

void main() {
  test('only the chosen product gets cheaper; it can be taken off again', () {
    final o = bill(), key = checkLines(o).first.key;
    applyProductDiscount(o, {key}, 25, 'sürekli müşteri', by: 'Kasa');
    expect(orderTotalCents(o), 23000);
    expect(checkLines(o).first.line['note'], 'İndirim %25 · sürekli müşteri');
    applyProductDiscount(o, {key}, 50, 'ikram', by: 'Kasa');
    expect(orderTotalCents(o), 18000);
    applyProductDiscount(o, {key}, 0, '', by: 'Kasa');
    expect(orderTotalCents(o), 28000);
    expect(() => applyProductDiscount(o, {key}, 10, '', by: 'Kasa'), throwsFormatException);
    recordPayment(o, 1000, 'Nakit', receivedCents: 1000);
    expect(() => applyProductDiscount(o, {key}, 10, 'ikram', by: 'Kasa'), throwsFormatException);
  });

  test('a phone correction: the price follows "Yarım porsiyon" in the note', () {
    final o = bill(), key = checkLines(o).first.key;
    editLocalLine(o, key, 1, 'Yarım porsiyon', const [], 'Sentetik');
    expect(orderTotalCents(o), 18000);
    editLocalLine(o, key, 1, 'bol limon', const [], 'Sentetik');
    expect(orderTotalCents(o), 28000);
  });

  testWidgets('dialog: whole bill or chosen product', (t) async {
    final o = bill();
    (int, String, Set<String>)? saved;
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(child: const Text('aç'), onPressed: () async =>
      saved = await showDialog(context: c, builder: (_) => DiscountDialog(grossCents: 28000, lines: checkLines(o)))))));
    await t.tap(find.text('aç'));
    await t.pumpAndSettle();
    await t.tap(find.text('Yalnız ürün'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('discount-line-${checkLines(o).last.key}')));
    await t.tap(find.byKey(const ValueKey('discount-50')));
    await t.enterText(find.byKey(const ValueKey('discount-reason')), 'ikram');
    await t.pumpAndSettle();
    expect(find.textContaining('Yeni toplam ${formatTry(4000)}'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('discount-apply')));
    await t.pumpAndSettle();
    expect((saved!.$1, saved!.$2, saved!.$3.single), (50, 'ikram', checkLines(o).last.key));
  });
}
