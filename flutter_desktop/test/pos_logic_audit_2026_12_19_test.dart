import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/operations.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

// Synthetic data only (Windows POS logic audit, 2026-12-19).
Json row({int qty = 1, int price = 100}) => {
  'productId': 0,
  'name': 'Falafel',
  'price': price,
  'qty': qty,
  'removed': <String>[],
  'note': '',
};
Json state() => {
  ...emptyPosState(),
  'localMenu': [
    {'id': 0, 'name': 'Falafel', 'category': 'wrap', 'price': 100},
  ],
  'settings': {'autoPrint': false},
};

void main() {
  test('cancel on a discounted, part-paid bill compares with the discounted rest', () {
    final s = state();
    final o = newLocalOrder(state: s, source: 'Masa', table: 1, productLines: [row(qty: 2)]);
    final id = o['id'] as int;
    final live = mutableOrder(s, id)!;
    applyOrderDiscount(live, 10, 'Sürekli müşteri', by: 'Kasa');
    expect(orderTotalCents(live), 18000);
    recordPayment(live, 8500, 'Kart');
    // One Falafel left: 100 ₺ − %10 = 90 ₺ ≥ 85 ₺ paid, so this is allowed.
    cancelProduct(s, id, '1:0', 1, 'Müşteri vazgeçti');
    expect(orderTotalCents(live), 9000);
    expect(orderDueCents(live), 500);
  });

  test('cancel is still refused when the paid amount would exceed the rest', () {
    final s = state();
    final o = newLocalOrder(state: s, source: 'Masa', table: 1, productLines: [row(qty: 2)]);
    final id = o['id'] as int;
    final live = mutableOrder(s, id)!;
    applyOrderDiscount(live, 10, 'Sürekli müşteri', by: 'Kasa');
    recordPayment(live, 9500, 'Kart');
    expect(
      () => cancelProduct(s, id, '1:0', 1, 'Müşteri vazgeçti'),
      throwsA(isA<FormatException>()),
    );
  });

  test('unknown order, product, guest or payment gives a Turkish message, not a crash', () {
    final s = state();
    final o = newLocalOrder(state: s, source: 'Masa', table: 1, productLines: [row()]);
    final id = o['id'] as int;
    final live = mutableOrder(s, id)!;
    expect(() => cancelLocalOrder(s, 999, 'x'), throwsA(isA<FormatException>()));
    expect(() => cancelProduct(s, id, '9:0', 1, 'x'), throwsA(isA<FormatException>()));
    expect(() => cancelProduct(s, id, '1:7', 1, 'x'), throwsA(isA<FormatException>()));
    expect(() => allocateProduct(live, 42, '1:0', 100), throwsA(isA<FormatException>()));
    expect(() => changeGuest(live, 42, 'Ali'), throwsA(isA<FormatException>()));
    expect(() => assignExistingPayment(live, 3, 1, 100), throwsA(isA<FormatException>()));
  });
}
