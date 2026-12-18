import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/reservation_checkin.dart';
import 'package:nohut_falafel_desktop/reservation_cloud_bridge.dart';

List<Json> live(Json s) => [for (final r in s['reservations'] as List) (r as Map).cast<String, dynamic>()];

// Synthetic guests, phones and prices only.
Json state() => {
      'employees': <dynamic>[],
      'orders': <dynamic>[],
      'nextId': 1200,
      'printJobs': <dynamic>[],
      'localMenu': [
        {'id': 10, 'name': 'Falafel Dürüm', 'price': 180, 'category': 'wrap'},
      ],
      'reservations': <dynamic>[],
    };

Json row({String state = 'pending', int revision = 0, Object? proposal, List<int> tables = const [5], String id = 'aaaaaaaa-0000-0000-0000-000000000001'}) => {
      'id': id,
      'reference': id.substring(0, 8).toUpperCase(),
      'slot': '2027-03-02T15:00:00+00:00',
      'party': 2,
      'tables': tables,
      'join': false,
      'name': 'Test Misafir',
      'phone': '+905550000001',
      'food': [
        {'name': 'Falafel Dürüm', 'qty': 2}
      ],
      'state': state,
      'revision': revision,
      'proposal': proposal,
      'createdAt': '2027-03-01T10:00:00Z',
    };

final now = DateTime.utc(2027, 3, 1, 12);

void main() {
  test('a website request appears as Onay bekliyor with its pre-order and phone customer', () {
    final s = state();
    expect(mergeCloudReservations(s, [row()], now: now), greaterThan(0));
    final r = live(s).single;
    expect(r['status'], 'awaitingConfirmation');
    expect(r['source'], 'Website');
    expect(r['tables'], [5]);
    expect(r['customerId'], isA<int>());
    expect(asMaps((r['preorder'] as Map)['lines']).single['cents'], 18000);
    // A second identical pull changes nothing.
    expect(mergeCloudReservations(s, [row()], now: now), 0);
    // Declined requests the PC never saw are not imported.
    expect(mergeCloudReservations(state(), [row(state: 'declined')], now: now), 0);
  });

  test('Onayla confirms locally, queues the decision, ok clears it', () {
    final s = state();
    mergeCloudReservations(s, [row()], now: now);
    final id = '${live(s).single['id']}';
    confirmWebsiteReservation(s, id, staffId: 'windows', now: now);
    final r = live(s).single;
    expect(r['status'], 'confirmed');
    final out = pendingCloudDecisions(s).single;
    expect(out.payload['action'], 'confirmed');
    expect(out.payload['id'], row()['id']);
    // While the decision is on its way, a pull does not undo it.
    mergeCloudReservations(s, [row()], now: now);
    expect(r['status'], 'confirmed');
    applyCloudDecisionResult(s, id, 'ok', now: now);
    expect(pendingCloudDecisions(s), isEmpty);
    // The next pull agrees.
    mergeCloudReservations(s, [row(state: 'confirmed', revision: 0)], now: now);
    expect(r['status'], 'confirmed');
  });

  test('a refused confirm (table taken on the site) goes back to Onay bekliyor with a reason', () {
    final s = state();
    mergeCloudReservations(s, [row()], now: now);
    final id = '${live(s).single['id']}';
    confirmWebsiteReservation(s, id, staffId: 'windows', now: now);
    applyCloudDecisionResult(s, id, 'conflict', now: now);
    final r = live(s).single;
    expect(r['status'], 'awaitingConfirmation');
    expect('${r['cloudError']}', contains('masa dolu'));
  });

  test('Onayla is refused when the table is already taken in the POS', () {
    final s = state();
    createStaffReservation(s,
        localStart: '2027-03-02T18:00', party: 2, tables: const [5], name: 'Yerel Misafir', phone: '05320000001', staffId: 'e', now: now);
    mergeCloudReservations(s, [row()], now: now);
    final web = live(s).firstWhere((r) => r['cloudId'] != null);
    expect(() => confirmWebsiteReservation(s, '${web['id']}', staffId: 'windows', now: now), throwsFormatException);
    expect(pendingCloudDecisions(s), isEmpty);
  });

  test('Reddet and İptal Et send declined / cancelled', () {
    final s = state();
    mergeCloudReservations(s, [row()], now: now);
    final id = '${live(s).single['id']}';
    declineWebsiteReservation(s, id, staffId: 'windows', now: now);
    expect(pendingCloudDecisions(s).single.payload['action'], 'declined');
    expect(live(s).single['status'], 'rejected');

    final t = state();
    mergeCloudReservations(t, [row(state: 'confirmed')], now: now);
    final tid = '${live(t).single['id']}';
    cancelStaffReservation(t, tid, reason: 'Müşteri iptal etti', staffId: 'windows', now: now);
    expect(pendingCloudDecisions(t).single.payload['action'], 'cancelled');
  });

  test('guest change request: accept moves the booking, reject keeps it', () {
    final s = state();
    final change = {'kind': 'edit', 'slot': '2027-03-02T16:00:00+00:00', 'tables': [3], 'party': 4};
    mergeCloudReservations(s, [row(state: 'confirmed', revision: 1, proposal: change)], now: now);
    final r = live(s).single;
    expect(r['cloudProposal'], isNotNull);
    answerWebsiteProposal(s, '${r['id']}', accept: true, staffId: 'windows', now: now);
    expect(r['tables'], [3]);
    expect(r['party'], 4);
    expect(r['start'], '2027-03-02T16:00:00.000Z');
    final out = pendingCloudDecisions(s).single.payload;
    expect(out['action'], 'accept');
    expect(out['revision'], 1);

    final c = state();
    mergeCloudReservations(c, [row(state: 'confirmed', revision: 2, proposal: {'kind': 'cancel'})], now: now);
    final cr = live(c).single;
    answerWebsiteProposal(c, '${cr['id']}', accept: false, staffId: 'windows', now: now);
    expect(cr['status'], 'confirmed');
    expect(pendingCloudDecisions(c).single.payload['action'], 'reject');
  });

  test('after Misafir Geldi the cloud no longer changes the booking; edit is blocked', () {
    final s = state();
    mergeCloudReservations(s, [row(state: 'confirmed')], now: now);
    final r = live(s).single;
    r['status'] = 'checkedIn';
    mergeCloudReservations(s, [row(state: 'confirmed', tables: [1])], now: now);
    expect(r['status'], 'checkedIn');
    expect(r['tables'], [5]);
    r['status'] = 'confirmed';
    expect(
        () => updateStaffReservation(s, '${r['id']}',
            localStart: '2027-03-02T18:30', party: 2, tables: const [5], name: 'Test Misafir', phone: '+905550000001',
            source: 'Website', staffId: 'e', now: now),
        throwsFormatException);
  });

  test('guest notifications: welcome after Misafir Geldi, thanks after the bill, each once', () {
    final s = state();
    mergeCloudReservations(s, [row(state: 'confirmed')], now: now);
    final r = live(s).single;
    expect(pendingGuestEvents(s), isEmpty);
    r['status'] = 'checkedIn';
    r['orderId'] = 77;
    (s['orders'] ??= <dynamic>[]) as List;
    (s['orders'] as List).add({'id': 77, 'closed': false});
    expect(pendingGuestEvents(s).map((e) => e.payload['kind']), ['arrived']);
    markGuestEventSent(s, '${r['id']}', 'arrived');
    expect(pendingGuestEvents(s), isEmpty);
    ((s['orders'] as List).last as Map)['closed'] = true;
    final done = pendingGuestEvents(s).single;
    expect(done.payload, {'id': r['cloudId'], 'kind': 'completed'});
    markGuestEventSent(s, '${r['id']}', 'completed');
    markGuestEventSent(s, '${r['id']}', 'completed');
    expect(r['cloudNotified'], ['arrived', 'completed']);
    expect(pendingGuestEvents(s), isEmpty);
  });

  test('staff bookings mirror: minimal fields, no name, website/old/bad rows left out', () {
    final now = DateTime.utc(2026, 12, 18, 18);
    final state = {'reservations': [
      {'id': 'a', 'ref': 'NF-5N4S', 'status': 'confirmed', 'start': '2026-12-18T19:00:00.000Z', 'party': 16,
       'tables': [2, 3, 4], 'name': 'Selma', 'source': 'Instagram'},
      {'id': 'b', 'ref': 'NF-K7W3', 'status': 'checkedIn', 'start': '2026-12-18T17:00:00.000Z', 'party': 2,
       'tables': <int>[], 'name': 'Ali Veli', 'phone': '+905321234567'},
      {'id': 'c', 'ref': '3FA9C21B', 'cloudId': 'x', 'status': 'confirmed', 'start': '2026-12-19T12:00:00.000Z', 'party': 2},
      {'id': 'd', 'ref': 'NF-Q2D9', 'status': 'completed', 'start': '2026-12-01T12:00:00.000Z', 'party': 4},
    ]};
    final rows = staffReservationMirror(state, now: now);
    expect(rows, [
      {'ref': 'NF-5N4S', 'slot': '2026-12-18T19:00:00.000Z', 'party': 16, 'tables': [2, 3, 4], 'state': 'confirmed'},
      {'ref': 'NF-K7W3', 'slot': '2026-12-18T17:00:00.000Z', 'party': 2, 'tables': <int>[], 'state': 'arrived',
       'phone': '+905321234567'},
    ]);
    expect(rows.any((r) => r.containsKey('name')), false);
  });

  test('closed bill of a booking goes to the guest ticket: lines and totals only', () {
    final now = DateTime.utc(2026, 12, 18, 18);
    final state = {
      'orders': [
        {'id': 7, 'source': 'Masa', 'closed': true, 'closedAt': '2026-12-18T17:30:00.000Z',
         'batches': [{'id': 1, 'lines': [{'name': 'Beyrut Tabağı', 'qty': 2, 'price': 310.0}]}],
         'payments': [{'method': 'Kart', 'amount': 620.0}]},
        {'id': 8, 'source': 'Masa', 'closed': false,
         'batches': [{'id': 1, 'lines': [{'name': 'Su', 'qty': 1, 'price': 15.0}]}], 'payments': <dynamic>[]},
      ],
      'reservations': [
        {'id': 'a', 'ref': 'NF-5N4S', 'status': 'completed', 'start': '2026-12-18T15:00:00.000Z', 'party': 16, 'orderId': 7, 'name': 'Selma'},
        {'id': 'b', 'ref': 'NF-K7W3', 'status': 'checkedIn', 'start': '2026-12-18T16:00:00.000Z', 'party': 2, 'orderId': 8},
      ],
    };
    expect(reservationBills(state, now: now), [
      {'ref': 'NF-5N4S', 'closedAt': '2026-12-18T17:30:00.000Z',
       'lines': [{'name': 'Beyrut Tabağı', 'qty': 2, 'cents': 31000}],
       'discountPercent': 0, 'discountCents': 0, 'totalCents': 62000, 'paidCents': 62000},
    ]);
  });
}
