import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/reservation_checkin.dart';

// Synthetic people and prices only.
Json state({List<Json> pre = const [], String status = 'confirmed', List<int> tables = const [3]}) => {
      'employees': <dynamic>[],
      'orders': <dynamic>[],
      'nextId': 1200,
      'printJobs': <dynamic>[],
      'localMenu': [
        {'id': 10, 'name': 'Beyrut Tabağı', 'price': 300, 'category': 'plate'},
        {'id': 11, 'name': 'Büyük Ayran', 'price': 40, 'category': 'drink'},
      ],
      'reservations': [
        {
          'id': 'r1',
          'ref': 'NF-TEST',
          'status': status,
          'start': '2027-03-02T16:30:00.000Z',
          'party': 4,
          'tables': tables,
          if (pre.isNotEmpty) 'preorder': {'state': 'accepted', 'lines': pre},
        }
      ],
    };

final at = DateTime.utc(2027, 3, 2, 16, 35);
Json? checkIn(Json s) =>
    checkInReservation(s, 'r1', staffName: 'Test Personel', staffId: 'emp-1', now: at);

void main() {
  test('Misafir Geldi opens the table with the pre-order on the bill', () {
    final s = state(pre: [
      {'productId': 10, 'name': 'Beyrut Tabağı', 'cents': 30000, 'qty': 2},
      {'productId': 11, 'name': 'Büyük Ayran', 'cents': 4000, 'qty': 4},
    ]);
    final order = checkIn(s)!;
    expect(order['source'], 'Masa');
    expect(order['table'], 3);
    expect(orderTotalCents(order), 76000);
    expect(orderPaidCents(order), 0, reason: 'a pre-order is never a payment');
    expect((order['reservation'] as Map)['ref'], 'NF-TEST');
    expect(activeTable(s, 3)!['id'], order['id']);
    final r = mutableReservation(s, 'r1')!;
    expect(r['status'], 'checkedIn');
    expect(r['orderId'], order['id']);
    expect((r['preorder'] as Map)['state'], 'converted');
  });

  test('pressing twice never creates a second order', () {
    final s = state(pre: [
      {'productId': 11, 'name': 'Büyük Ayran', 'cents': 4000, 'qty': 1},
    ]);
    final first = checkIn(s)!;
    final again = checkIn(s)!;
    expect(again['id'], first['id']);
    expect((s['orders'] as List).length, 1);
  });

  test('changed price stops check-in instead of silently repricing', () {
    final s = state(pre: [
      {'productId': 10, 'name': 'Beyrut Tabağı', 'cents': 28000, 'qty': 1},
    ]);
    expect(() => checkIn(s), throwsFormatException);
    expect(s['orders'], isEmpty);
    expect(mutableReservation(s, 'r1')!['status'], 'confirmed');
  });

  test('without pre-order the table is seated and the first order links once', () {
    final s = state();
    expect(checkIn(s), isNull);
    expect(reservationBadgeForTable(s, 3, at), 'Misafir oturdu · sipariş bekleniyor');
    final order = newLocalOrder(state: s, source: 'Masa', table: 3, productLines: [
      {'productId': 11, 'name': 'Büyük Ayran', 'price': 40, 'qty': 1},
    ]);
    linkSeatedReservation(s, order);
    expect((order['reservation'] as Map)['id'], 'r1');
    expect(mutableReservation(s, 'r1')!['orderId'], order['id']);
    expect(reservationBadgeForTable(s, 3, at), isNull);
  });

  test('busy table, unconfirmed or cancelled reservation are refused', () {
    final busy = state();
    newLocalOrder(state: busy, source: 'Masa', table: 3, productLines: [
      {'productId': 11, 'name': 'Büyük Ayran', 'price': 40, 'qty': 1},
    ]);
    expect(() => checkIn(busy), throwsFormatException);
    expect(() => checkIn(state(status: 'awaitingConfirmation')), throwsFormatException);
    expect(() => checkIn(state(status: 'cancelled')), throwsFormatException);
  });

  test('multi-table reservation opens the bill on the lowest table and keeps all tables', () {
    final s = state(tables: [4, 3], pre: [
      {'productId': 11, 'name': 'Büyük Ayran', 'cents': 4000, 'qty': 8},
    ]);
    final order = checkIn(s)!;
    expect(order['table'], 3);
    expect((order['reservation'] as Map)['tables'], [4, 3]);
  });

  test('upcoming confirmed booking shows a badge without the guest name', () {
    final s = state();
    final badge = reservationBadgeForTable(s, 3, DateTime.utc(2027, 3, 2, 15, 30))!;
    expect(badge, 'Rezerve 19:30 · 4 kişi');
  });
}
