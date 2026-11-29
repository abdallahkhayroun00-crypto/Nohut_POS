// Teslim Edildi works for table orders too and never closes the table.
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/operations.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

void main() {
  counterModeTests();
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

void counterModeTests() {
  Json line() => {'productId': 1, 'name': 'Ayran', 'price': 35, 'qty': 1, 'removed': <String>[], 'note': ''};
  Json state() => {
        ...emptyPosState(),
        'localMenu': [{'id': 1, 'name': 'Ayran', 'category': 'drink', 'price': 35}],
      };

  test('Yerinde counter order: full payment = delivered and closed; partial is not', () {
    final s = state();
    final o = newLocalOrder(state: s, source: 'Gel-Al', serviceMode: 'Yerinde',
        productLines: [line(), line()]);
    expect(o['serviceMode'], 'Yerinde');
    recordPayment(o, 3500, 'Nakit', receivedCents: 3500);
    finishPickupIfSettled(o);
    expect(o['deliveredAt'], isNull, reason: '35 of 70 TL paid');
    recordPayment(o, 3500, 'Kart');
    finishPickupIfSettled(o);
    expect(o['serviceStatus'], 'Teslim Edildi');
    expect(o['deliveredAt'], isNotNull);
    expect(o['closed'], true);
  });

  test('Paket keeps the manual handover; Masa never takes a serviceMode', () {
    final s = state();
    final p = newLocalOrder(state: s, source: 'Gel-Al', productLines: [line()]);
    expect(p['serviceMode'], 'Paket');
    recordPayment(p, 3500, 'Kart');
    finishPickupIfSettled(p);
    expect(p['deliveredAt'], isNull);
    expect(p['closed'], isNot(true));
    final m = newLocalOrder(state: s, source: 'Masa', table: 2, serviceMode: 'Yerinde', productLines: [line()]);
    expect(m['serviceMode'], isNull);
    recordPayment(m, 3500, 'Kart');
    finishPickupIfSettled(m);
    expect(m['deliveredAt'], isNull);
    expect(() => newLocalOrder(state: s, source: 'Gel-Al', serviceMode: 'x', productLines: [line()]),
        throwsFormatException);
  });
}
