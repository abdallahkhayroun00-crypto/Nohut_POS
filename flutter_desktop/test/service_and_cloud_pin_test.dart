import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_pin_check.dart';
import 'package:nohut_falafel_desktop/service_stats.dart';

void main() {
  test('service times: Masa and Gel-Al, forgotten or typed-in slips left out', () {
    Map<String, dynamic> o(String source, {int? table, String? delivered, String? closed, bool cancelled = false}) => {
      'source': source, 'table': table, 'createdAt': '2026-12-22T10:00:00Z', 'deliveredAt': delivered, 'closedAt': closed,
      'cancelled': cancelled, 'batches': []};
    final s = serviceStats({'orders': [
      o('Masa', table: 3, delivered: '2026-12-22T10:10:00Z', closed: '2026-12-22T11:00:00Z'),
      o('Masa', table: 3, delivered: '2026-12-22T10:00:00Z', closed: '2026-12-22T11:40:00Z'),
      o('Masa', table: 5, delivered: '2026-12-22T18:00:00Z'),
      o('Gel-Al', delivered: '2026-12-22T10:20:00Z', closed: '2026-12-22T10:20:00Z'),
      o('Masa', table: 1, delivered: '2026-12-22T10:50:00Z', cancelled: true),
      o('Trendyol Go', delivered: '2026-12-22T10:50:00Z'),
    ]}, '2026-12-22', '2026-12-22');
    expect((s.deliveryMinutes, s.deliveryOrders), (15, 2));
    expect((s.stayMinutes, s.stayOrders), (80, 2));
    expect([for (final t in s.tables) (t.table, t.orders)], [('Masa 3', 2), ('Masa 5', 1)]);
  });

  test('the cloud PIN check: only an active Personel with the right PIN, session closed', () async {
    final paths = <String>[];
    Future<bool> run({String role = 'Personel', String status = 'member', int code = 200, String pin = '48263', bool down = false}) =>
        CloudPinCheck((path, body, {bearer}) async {
          if (down) throw const FormatException('offline');
          paths.add(path);
          if (path.endsWith('nohut_link_username_status')) return (200, {'status': status, 'role': role});
          if (path.contains('token')) {
            expect(body['email'], 'selma@users.nohut.invalid');
            expect(body['password'], await CloudPinCheck.derive(pin, 'selma'));
            return (code, code == 200 ? {'access_token': 'a'} : {'error': 'invalid_grant'});
          }
          expect(bearer, 'a');
          return (204, null);
        }).matches(' Selma ', pin);
    expect(await run(), isTrue);
    expect(paths.last, contains('logout'));
    expect(await run(code: 400), isFalse);
    expect(await run(role: 'Yönetici'), isFalse);
    expect(await run(status: 'pending'), isFalse);
    expect(await run(pin: '123'), isFalse);
    expect(await run(down: true), isFalse);
  });
}
