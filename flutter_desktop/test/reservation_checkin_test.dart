import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/customer_accounts.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/reservation_form.dart';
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
  group('edit, cancel, no-show, plan badge', lifecycleTests);
  group('staff phone commands', phoneCommandTests);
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

  test('invalid name or phone is refused; a single first name is fine for staff', () {
    final s = state()..['reservations'] = <dynamic>[];
    expect(
        () => createStaffReservation(s,
            localStart: '2027-03-02T19:30', party: 2, tables: const [1], name: 'S1', phone: '05320000001', staffId: 'e', now: created),
        throwsFormatException);
    expect(
        () => createStaffReservation(s,
            localStart: '2027-03-02T19:30', party: 2, tables: const [1], name: 'Selma', phone: '0532', staffId: 'e', now: created),
        throwsFormatException);
    final r = createStaffReservation(s,
        localStart: '2027-03-02T19:30', party: 2, tables: const [1], name: 'Selma', phone: '05320000001', staffId: 'e', now: created);
    expect(r['name'], 'Selma');
  });

  test('16 guests and no table: booked, the table is chosen at check-in', () {
    final s = state()..['reservations'] = <dynamic>[];
    final r = createStaffReservation(s,
        localStart: '2027-03-02T19:30', party: 16, tables: const [], name: 'Büyük Grup', phone: '05320000009', staffId: 'emp-1', now: created);
    expect(r['tables'], isEmpty);
    expect(r['arrangement'], 'unassigned');
    final serve = DateTime.parse(r['start'] as String).add(const Duration(minutes: 1));
    expect(() => checkInReservation(s, r['id'] as String, staffName: 'Ali', staffId: 'emp-1', now: serve),
        throwsA(isA<FormatException>()));
    checkInReservation(s, r['id'] as String, staffName: 'Ali', staffId: 'emp-1', table: 4, now: serve);
    expect(r['status'], 'checkedIn');
    expect(r['tables'], [4]);
    expect(r['seatedTable'], 4);
  });

  test('Instagram booking without a phone keeps the Instagram name; Telefon still needs one', () {
    final s = state()..['reservations'] = <dynamic>[];
    final r = createStaffReservation(s,
        localStart: '2027-03-02T19:30', party: 3, tables: const [1], name: 'İnsta Misafir', phone: '',
        source: 'Instagram', contact: '@nohut.misafir', staffId: 'emp-1', now: created);
    expect(r.containsKey('phone'), isFalse);
    expect(r.containsKey('customerId'), isFalse);
    expect(r['contact'], '@nohut.misafir');
    expect(reservationWhatsAppUrl(r), isNull);
    expect(
        () => createStaffReservation(s,
            localStart: '2027-03-02T19:30', party: 2, tables: const [2], name: 'Telefon Misafir', phone: '',
            staffId: 'emp-1', now: created),
        throwsA(anything));
    // A number given later links the booking to the customer record.
    updateStaffReservation(s, r['id'] as String,
        localStart: '2027-03-02T19:30', party: 3, tables: const [1], name: 'İnsta Misafir', phone: '05320000044',
        source: 'Instagram', staffId: 'emp-1', now: created);
    expect(r['phone'], '+905320000044');
    expect(r['customerId'], isNotNull);
    expect(r['contact'], '@nohut.misafir');
  });

  test('bookings made at the same instant never share an id', () {
    final s = state()..['reservations'] = <dynamic>[];
    final ids = {
      for (var i = 0; i < 200; i++)
        createStaffReservation(s,
            localStart: '2027-03-02T19:30', party: 16, tables: const [], name: 'Test Misafir', phone: '05320000055',
            staffId: 'emp-1', now: created)['id'],
    };
    expect(ids, hasLength(200));
  });

  test('Sil removes a booking; a seated one cannot be deleted; Instagram number can be cleared', () {
    final s = state()..['reservations'] = <dynamic>[];
    final a = createStaffReservation(s,
        localStart: '2027-03-02T19:30', party: 16, tables: const [1, 2, 3, 4, 5], name: 'Ömer Yılmaz', phone: '05320000055',
        source: 'Instagram', staffId: 'emp-1', now: created);
    final b = createStaffReservation(s,
        localStart: '2027-03-02T14:00', party: 2, tables: const [1], name: 'Test Misafir', phone: '05320000056', staffId: 'emp-1', now: created);
    deleteReservation(s, b['id'] as String);
    expect((s['reservations'] as List).length, 1);
    updateStaffReservation(s, a['id'] as String,
        localStart: '2027-03-02T19:30', party: 16, tables: const [1, 2, 3, 4, 5], name: 'Selma', phone: '',
        source: 'Instagram', contact: '', staffId: 'emp-1', now: created);
    // Staff may write just a first name; Instagram name stays optional.
    expect(a['name'], 'Selma');
    expect(a.containsKey('contact'), isFalse);
    expect(
        () => updateStaffReservation(s, a['id'] as String,
            localStart: '2027-03-02T19:30', party: 16, tables: const [1, 2, 3, 4, 5], name: 'Selma', phone: '123',
            source: 'Telefon', staffId: 'emp-1', now: created),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('Telefon numarası geçersiz'))));
    expect(a.containsKey('phone'), isFalse);
    expect(a.containsKey('customerId'), isFalse);
    a['status'] = 'checkedIn';
    expect(() => deleteReservation(s, a['id'] as String), throwsFormatException);
  });

  test('a seated group on Masa 1+2+3 keeps one bill; Masa 2 and 3 point to Masa 1', () {
    final s = state(tables: const [1, 2, 3], pre: [
      {'productId': 10, 'name': 'Beyrut Tabağı', 'cents': 30000, 'qty': 2},
    ]);
    expect(reservationGroupHost(s, 2), isNull);
    final order = checkIn(s)!;
    expect(order['table'], 1);
    expect(reservationGroupHost(s, 1), isNull);
    expect(reservationGroupHost(s, 2)?.table, 1);
    expect(reservationGroupHost(s, 3)?.label, 'Masa 1 grubu · 4 kişi');
    expect(reservationGroupHost(s, 4), isNull);
    order['closed'] = true;
    expect(reservationGroupHost(s, 2), isNull);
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

void lifecycleTests() {
  final made = DateTime.utc(2027, 3, 2, 9);
  Json make(Json s, {String start = '2027-03-02T19:30', List<int> tables = const [3], String phone = '0532 000 00 01'}) =>
      createStaffReservation(s, localStart: start, party: 4, tables: tables, name: 'Örnek Misafir', phone: phone, staffId: 'emp-1', now: made);
  Json fresh() => state()..['reservations'] = <dynamic>[];

  test('edit moves the booking, keeps its own slot free, refuses a taken table', () {
    final s = fresh();
    final a = make(s), b = make(s, start: '2027-03-02T19:30', tables: [4], phone: '0532 000 00 02');
    a['contactState'] = 'customerReplied';
    final moved = updateStaffReservation(s, a['id'] as String,
        localStart: '2027-03-02T20:00', party: 5, tables: [3], name: 'Örnek Misafir', phone: '0532 000 00 01',
        source: 'Telefon', staffId: 'emp-1', now: made);
    expect(moved['start'], '2027-03-02T17:00:00.000Z', reason: '20:00 Istanbul, overlapping its own old slot is fine');
    expect(moved['party'], 5);
    expect(moved.containsKey('contactState'), isFalse, reason: 'a new time asks the guest again');
    expect(() => updateStaffReservation(s, a['id'] as String,
            localStart: '2027-03-02T19:30', party: 4, tables: [4], name: 'Örnek Misafir', phone: '0532 000 00 01',
            source: 'Telefon', staffId: 'emp-1', now: made),
        throwsFormatException, reason: 'table 4 is held by the other booking');
    expect(b['tables'], [4]);
    expect([for (final h in moved['history'] as List) h['action']], contains('edited'));
  });

  test('a seated or cancelled booking cannot be edited', () {
    final s = fresh();
    final r = make(s);
    cancelStaffReservation(s, r['id'] as String, reason: 'Müşteri iptal etti', staffId: 'emp-1', now: made);
    expect(r['status'], 'cancelled');
    expect(() => updateStaffReservation(s, r['id'] as String,
        localStart: '2027-03-02T20:00', party: 4, tables: [3], name: 'Örnek Misafir', phone: '05320000001',
        source: 'Telefon', staffId: 'emp-1', now: made), throwsFormatException);
    // Freed: the same table and time can be booked again.
    expect(make(s, phone: '0532 000 00 09')['tables'], [3]);
  });

  test('cancel needs a reason and is refused while the bill is open', () {
    final s = fresh();
    final r = make(s);
    expect(() => cancelStaffReservation(s, r['id'] as String, reason: ' ', staffId: 'emp-1', now: made), throwsFormatException);
    checkInReservation(s, r['id'] as String, staffName: 'Test', staffId: 'emp-1', now: DateTime.utc(2027, 3, 2, 16, 35));
    expect(() => cancelStaffReservation(s, r['id'] as String, reason: 'x', staffId: 'emp-1', now: made), throwsFormatException);
  });

  test('Gelmedi only after the grace period', () {
    final s = fresh();
    final r = make(s);
    expect(() => markReservationNoShow(s, r['id'] as String, staffId: 'emp-1', now: DateTime.utc(2027, 3, 2, 16, 40)),
        throwsFormatException);
    markReservationNoShow(s, r['id'] as String, staffId: 'emp-1', now: DateTime.utc(2027, 3, 2, 16, 50));
    expect(r['status'], 'noShow');
  });

  test('plan badge: confirmed and awaiting soon, never the guest name', () {
    final s = fresh();
    final r = make(s);
    final at = DateTime.utc(2027, 3, 2, 15, 45);
    expect(reservationBadgeForTable(s, 3, at), 'Rezerve 19:30 · 4 kişi');
    r['status'] = 'awaitingConfirmation';
    expect(reservationBadgeForTable(s, 3, at), 'Onay bekliyor 19:30 · 4 kişi');
    expect(reservationBadgeForTable(s, 3, DateTime.utc(2027, 3, 2, 10)), isNull, reason: 'too far ahead');
    expect(reservationBadgeForTable(s, 4, at), isNull);
  });

  test('one customer for 0532…, +90 532… and 90532…; suggestions from a few digits', () {
    final s = fresh();
    final id = savePickupCustomer(s, name: 'Örnek Gel-Al', phone: '0532 000 00 01');
    final r = make(s, phone: '+90 532 000 00 01');
    expect(r['customerId'], id);
    expect(savePickupCustomer(s, name: 'Örnek Gel-Al', phone: '905320000001'), id);
    final customers = savedCustomers(s);
    expect(matchingCustomers(customers, '0532', ''), hasLength(1));
    expect(matchingCustomers(customers, '532 000', ''), hasLength(1));
    expect(matchingCustomers(customers, '05', ''), isEmpty, reason: 'too few digits');
    expect(matchingCustomers(customers, '', 'örnek'), hasLength(1));
  });
}

void phoneCommandTests() {
  final made = DateTime.utc(2027, 3, 2, 9);
  final staff = {'id': 2, 'name': 'Test Personel A', 'active': true};
  test('a phone booking with a pre-order takes names and prices from the menu', () {
    final s = state()..['reservations'] = <dynamic>[]..['localMenu'] = [
      {'id': 901, 'name': 'Falafel Porsiyon', 'category': 'plate', 'price': 200, 'active': true}];
    final created = applyStaffReservationAction(s, {
      'action': 'reservation.create', 'name': 'Örnek Misafir', 'phone': '0532 000 00 05', 'date': '2027-03-02',
      'time': '19:30', 'party': 3, 'tables': [2], 'source': 'WhatsApp',
      'lines': [{'productId': 901, 'qty': 2, 'expectedPriceCents': 20000, 'note': 'Yarım porsiyon', 'removed': <String>[], 'adjustmentCents': -10000}],
    }, staff, now: made);
    final r = asMaps(s['reservations']).singleWhere((r) => r['id'] == created['reservationId']);
    final line = asMaps((r['preorder'] as Map)['lines']).single;
    expect((line['name'], line['cents'], (line['line'] as Map)['price']), ('Falafel Porsiyon', 20000, 100));
  });
  test('phone commands: create, edit, WhatsApp, cancel; projection hides history', () {
    final s = state()..['reservations'] = <dynamic>[];
    final created = applyStaffReservationAction(s, {
      'action': 'reservation.create', 'name': 'Örnek Misafir', 'phone': '0532 000 00 05', 'date': '2027-03-02',
      'time': '19:30', 'party': 3, 'tables': [2], 'source': 'WhatsApp',
    }, staff, now: made);
    final id = created['reservationId'] as String;
    applyStaffReservationAction(s, {'action': 'reservation.edit', 'reservationId': id, 'name': 'Örnek Misafir',
      'phone': '0532 000 00 05', 'date': '2027-03-02', 'time': '20:00', 'party': 3, 'tables': [2], 'source': 'WhatsApp'}, staff, now: made);
    applyStaffReservationAction(s, {'action': 'reservation.whatsappRequested', 'reservationId': id}, staff, now: made);
    final view = staffReservationProjection(s, made).single;
    expect(view['start'], '2027-03-02T17:00:00.000Z');
    expect(view['contactState'], 'requested');
    expect(view['whatsappUrl'], startsWith('https://wa.me/905320000005?text='));
    expect(view.containsKey('history'), isFalse);
    expect(view.containsKey('customerId'), isFalse);
    expect(() => applyStaffReservationAction(s, {'action': 'reservation.cancel', 'reservationId': id}, staff, now: made),
        throwsFormatException, reason: 'reason required');
    applyStaffReservationAction(s, {'action': 'reservation.cancel', 'reservationId': id, 'reason': 'Ulaşılamadı'}, staff, now: made);
    expect(staffReservationProjection(s, made).single['status'], 'cancelled');
    expect(() => applyStaffReservationAction(s, {'action': 'reservation.delete', 'reservationId': id}, staff, now: made),
        throwsFormatException);
  });
}
