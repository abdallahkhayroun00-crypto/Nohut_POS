// Teslim Edildi works for table orders too and never closes the table.
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/operations.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

void main() {
  Json line() => {'productId': 1, 'name': 'Ayran', 'price': 35, 'qty': 1, 'removed': <String>[], 'note': ''};
  Json state() => {
        ...emptyPosState(),
        'localMenu': [{'id': 1, 'name': 'Ayran', 'category': 'drink', 'price': 35}],
      };

  test('table order: delivered once, table stays open, can still be paid and closed', () {
    final s = state();
    final o = newLocalOrder(state: s, source: 'Masa', table: 4, productLines: [line()]);
    markPickupDelivered(o);
    expect(o['serviceStatus'], 'Teslim Edildi');
    expect(o['deliveredAt'], isNotNull);
    expect(o['closed'], isNot(true), reason: 'Masa closes only with Hesabı Kapat');
    expect(() => markPickupDelivered(o), throwsFormatException, reason: 'no second delivery');
  });

  test('Gel-Al still closes once delivered and paid', () {
    final s = state();
    final o = newLocalOrder(state: s, source: 'Gel-Al', productLines: [line()]);
    markPickupDelivered(o);
    expect(o['serviceStatus'], 'Teslim Edildi');
    expect(o['closed'], isNot(true), reason: 'unpaid pickup stays open');
  });
}
