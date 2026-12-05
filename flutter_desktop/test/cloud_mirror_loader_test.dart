import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_mirror_loader.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:sqlite3/sqlite3.dart';

Map<String, dynamic> reply({String status = 'ok', Object? rev = 9, List<Map<String, dynamic>>? orders}) => {
  'status': status, 'sourceRevision': rev,
  'state': {
    'employees': [{'id': 5, 'name': 'Deniz', 'active': true}],
    'localMenu': [{'id': 42, 'name': 'Falafel', 'category': 'Dürüm', 'price': 125.5, 'active': true}],
    'orders': orders ?? [
      {'id': 2, 'source': 'Gel-Al', 'createdAt': '2026-12-05T10:00:00Z', 'closed': true, 'batches': [{'id': 1, 'lines': [{'qty': 1, 'price': 100.0, 'name': 'Falafel'}]}], 'payments': [
        {'syncId': 'c9999999-9999-4999-8999-999999999991', 'method': 'Kart', 'amount': 100.0, 'createdAt': '2026-12-05T10:05:00Z', 'refunds': []}]},
      {'id': 5, 'dailyNumber': 3, 'numberDay': '2026-12-05', 'source': 'Gel-Al', 'createdAt': '2026-12-05T11:00:00Z',
        'closedAt': null, 'closed': false, 'cancelled': false, 'cancelReason': null, 'cancelledAt': null, 'tableReleased': false,
        'serviceStatus': null, 'pickupChannel': 'Telefon', 'customer': {'time': '12:30'},
        'serviceStartedAt': null, 'readyAt': null, 'deliveredAt': null,
        'batches': [{'id': 1, 'createdAt': '2026-12-05T11:00:00Z', 'staff': 'Deniz', 'lines': [
          {'syncId': 'c9999999-9999-4999-8999-999999999993', 'productId': 42, 'name': 'Falafel', 'qty': 1, 'price': 50.0, 'voided': false, 'correction': false}]}],
        'payments': [], 'guestChecks': []},
    ],
  },
};

void main() {
  PosStore sealed() { final s = PosStore.mirror()..sealMirror(); addTearDown(s.dispose); return s; }

  test('fills the sealed mirror and records how fresh the copy is', () async {
    final store = sealed();
    final loader = CloudMirrorLoader(store, (f, t) async => reply(), clock: () => DateTime.utc(2026, 12, 5, 12));
    final r = await loader.refresh('2026-12-01', '2026-12-05');
    expect((r.sourceRevision, r.orders), (9, 2));
    final data = store.read().data;
    expect((data['orders'] as List).length, 2);
    expect(data['nextId'], 6);
    expect(loader.lastLoad!.sourceRevision, 9);
    expect(loader.lastLoad!.loadedAt, DateTime.utc(2026, 12, 5, 12));
    expect((data['localMenu'] as List).single['id'], 42);
  });

  test('refusal or malformed reply keeps the previous mirror and throws', () async {
    final store = sealed();
    await CloudMirrorLoader(store, (f, t) async => reply()).refresh('2026-12-01', '2026-12-05');
    for (final bad in [reply(status: 'missing_permission'), reply(rev: 'x'),
        reply(orders: [{'source': 'Gel-Al'}])]) {
      await expectLater(CloudMirrorLoader(store, (f, t) async => bad).refresh('2026-12-01', '2026-12-05'),
          throwsA(isA<MirrorUnavailable>()));
    }
    expect((store.read().data['orders'] as List).length, 2);
  });

  test('UI-side writes stay refused after loading', () async {
    final store = sealed();
    await CloudMirrorLoader(store, (f, t) async => reply()).refresh('2026-12-01', '2026-12-05');
    final head = store.read();
    expect(() => store.replace(<String, dynamic>{...head.data}, head.revision), throwsA(isA<SqliteException>()));
  });

  test('refuses to fill an authoritative store', () {
    expect(() => CloudMirrorLoader(PosStore(databaseFile: ':memory:'), (f, t) async => reply()), throwsArgumentError);
  });
}
