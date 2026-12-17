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
  group('staff create', staffCreateTests);
  group('link open bill', linkTests);
  group('whatsapp confirmation', whatsAppTests);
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

void linkTests() {
  Json open(Json s, int table) => newLocalOrder(state: s, source: 'Masa', table: table, productLines: [
        {'productId': 11, 'name': 'Büyük Ayran', 'price': 40, 'qty': 2},
      ]);
  Json link(Json s, int orderId) => linkOrderToReservation(s, orderId, 'r1',
      staffName: 'Test Personel', staffId: 'emp-1', now: at);

  test('Rezervasyona Bağla adds the pre-order to an open bill and keeps its lines', () {
    final s = state(pre: [
      {'productId': 10, 'name': 'Beyrut Tabağı', 'cents': 30000, 'qty': 1},
    ]);
    final o = open(s, 3);
    expect(linkableReservations(s, at).map((r) => r['id']), ['r1']);
    link(s, o['id'] as int);
    expect(orderTotalCents(o), 8000 + 30000);
    expect((o['batches'] as List).length, 2);
    final r = mutableReservation(s, 'r1')!;
    expect(r['status'], 'checkedIn');
    expect(r['orderId'], o['id']);
    expect(linkableReservations(s, at), isEmpty);
  });

  test('repeat link is a no-op; a second bill or second reservation is refused', () {
    final s = state(pre: [
      {'productId': 10, 'name': 'Beyrut Tabağı', 'cents': 30000, 'qty': 1},
    ]);
    final o = open(s, 3);
    link(s, o['id'] as int);
    link(s, o['id'] as int);
    expect(orderTotalCents(o), 38000);
    final other = open(s, 1);
    expect(() => link(s, other['id'] as int), throwsFormatException);
  });

  test('guest seated at another table is recorded, not refused', () {
    final s = state();
    final o = open(s, 5);
    link(s, o['id'] as int);
    final r = mutableReservation(s, 'r1')!;
    expect(r['seatedTable'], 5);
    expect((r['history'] as List).any((h) => h['action'] == 'seatedAtOtherTable'), isTrue);
  });

  test('cancelled reservation cannot be linked', () {
    final s = state(status: 'cancelled');
    final o = open(s, 3);
    expect(() => link(s, o['id'] as int), throwsFormatException);
    expect(o['reservation'], isNull);
  });
}

void staffCreateTests() {
  final created = DateTime.utc(2027, 3, 2, 9);
  Json make(Json s, {String phone = '0532 000 00 01', List<int> tables = const [3], String start = '2027-03-02T19:30'}) =>
      createStaffReservation(s,
          localStart: start, party: 4, tables: tables, name: 'Örnek Misafir', phone: phone, staffId: 'emp-1', now: created,
          cartLines: [
            {'productId': 10, 'name': 'Beyrut Tabağı', 'price': 300, 'qty': 1, 'note': 'acısız'},
          ]);

  test('staff reservation is confirmed, keyed by phone and blocks the table', () {
    final s = state()..['reservations'] = <dynamic>[];
    final r = make(s);
    expect(r['status'], 'confirmed');
    expect(r['phone'], '+905320000001');
    expect(r['tables'], [3]);
    expect(r['ref'], startsWith('NF-'));
    expect(() => make(s, phone: '05320000002'), throwsFormatException, reason: 'same table, same time');
    final again = make(s, start: '2027-03-02T21:00', phone: '+90 532 000 00 01');
    expect(again['customerId'], r['customerId'], reason: 'same phone, same customer');
    expect((s['customers'] as List).length, 1);
  });

  test('check-in keeps the full cart line and puts the customer id on the bill', () {
    final s = state()..['reservations'] = <dynamic>[];
    final r = make(s);
    final order = checkInReservation(s, r['id'] as String,
        staffName: 'Test', staffId: 'emp-1', now: DateTime.utc(2027, 3, 2, 16, 35))!;
    final line = activeLines(order).single;
    expect(line['note'], 'acısız');
    expect((order['customer'] as Map)['id'], r['customerId']);
    expect((order['customer'] as Map).containsKey('phone') ? (order['customer'] as Map)['phone'] : '', isNot(contains('532')));
    final h = customerHistory(s, r['customerId'] as int);
    expect(h.reservations.single['id'], r['id']);
    expect(h.orders.single['id'], order['id']);
  });

  test('invalid name or phone is refused', () {
    final s = state()..['reservations'] = <dynamic>[];
    expect(
        () => createStaffReservation(s,
            localStart: '2027-03-02T19:30', party: 2, tables: const [1], name: 'Tek', phone: '05320000001', staffId: 'e', now: created),
        throwsA(anything));
  });
}

void whatsAppTests() {
  Json booked(String status) {
    final s = state(status: status, pre: [
      {'productId': 10, 'name': 'Beyrut Tabağı', 'cents': 30000, 'qty': 2},
    ]);
    final r = (s['reservations'] as List).first as Json;
    r['name'] = 'Örnek Misafir';
    r['phone'] = '+905320000007';
    return s;
  }

  Json first(Json s) => (s['reservations'] as List).first as Json;

  test('ready message carries ref, Istanbul time, party, table, pre-order and asks ONAYLIYORUM', () {
    final s = booked('confirmed');
    final text = reservationWhatsAppText(first(s));
    expect(text, contains('Rezervasyon No: NF-TEST'));
    expect(text, contains('Tarih: 2 Mart Salı'));
    expect(text, contains('Saat: 19:30'));
    expect(text, contains('Kişi: 4'));
    expect(text, contains('Masa: 3'));
    expect(text, contains('• 2 × Beyrut Tabağı'));
    expect(text, contains('ONAYLIYORUM'));
    final url = Uri.parse(reservationWhatsAppUrl(first(s))!);
    expect(url.host, 'wa.me');
    expect(url.path, '/905320000007');
    expect(url.queryParameters['text'], text);
  });

  test('no full phone, no link (masked numbers stay masked)', () {
    final s = booked('confirmed');
    first(s)
      ..remove('phone')
      ..['phoneMasked'] = '+90 ••• ••• 07';
    expect(reservationWhatsAppUrl(first(s)), isNull);
  });

  test('requested, then the recorded reply confirms an awaiting booking', () {
    final s = booked('awaitingConfirmation');
    markWhatsAppRequested(s, 'r1', staffId: 'pos-windows', now: at);
    expect(first(s)['contactState'], 'requested');
    markWhatsAppConfirmed(s, 'r1', staffId: 'pos-windows', now: at);
    expect(first(s)['status'], 'confirmed');
    expect(first(s)['contactState'], 'customerReplied');
    expect((first(s)['confirmation'] as Map)['method'], 'whatsappReply');
    expect([for (final h in first(s)['history'] as List) h['action']], ['whatsappRequested', 'whatsappConfirmed']);
  });

  test('a cancelled booking cannot be confirmed by a reply', () {
    final s = booked('cancelled');
    expect(() => markWhatsAppConfirmed(s, 'r1', staffId: 'pos-windows', now: at), throwsFormatException);
  });
}
