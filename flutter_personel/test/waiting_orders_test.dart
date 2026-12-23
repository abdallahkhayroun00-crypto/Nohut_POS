import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/cloud_link.dart' hide Json;
import 'package:nohut_personel/cloud_session.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/tables_board.dart';
import 'package:nohut_personel/waiting_orders.dart';

class _Mem implements SessionStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async => value == null ? m.remove(key) : m[key] = value;
}

Json order(int id) => {'id': id, 'source': 'Masa', 'table': 2, 'totalCents': 28000, 'paidCents': 0, 'dueCents': 28000};
Json wait(String id, int order, {String action = 'pay', int? cents, String state = 'waiting', int? guest}) => {
  'requestId': id, 'orderId': order, 'action': action, 'amountCents': cents, 'method': 'Kart', 'by': 'Deniz',
  'guestId': guest, 'state': state};

void main() {
  test('money that waits for the POS is not asked again', () {
    final out = overlayWaiting([order(1), order(2)], [wait('a', 1, cents: 10000), wait('b', 1, cents: 18000)]);
    expect(boardDue(out[0]), 0);
    expect(boardPaid(out[0]), 28000);
    expect(boardStatus(out[0]).$1, 'Ödeme bekliyor');
    expect(openOf(out, 'Masa'), hasLength(2), reason: 'the table stays until Kapat');
    expect(out[1], order(2));
    // Kapat waits too: the table is free on the phones.
    expect(openOf(overlayWaiting([order(1)], [wait('a', 1, cents: 28000), wait('c', 1, action: 'close')]), 'Masa'), isEmpty);
  });

  test('a refused payment is due again and named, until the bill is paid', () {
    final no = wait('a', 1, cents: 28000, state: 'refused');
    final out = overlayWaiting([order(1)], [no]).single;
    expect(boardDue(out), 28000);
    expect((out['refusedPayment'] as Map)['requestId'], 'a');
    expect(overlayWaiting([order(1)], [no, wait('b', 1, cents: 28000)]).single.containsKey('refusedPayment'), false);
  });

  test("a person's share of a split bill", () {
    final o = {...order(1), 'guestChecks': [{'id': 1, 'balanceCents': 14000}, {'id': 2, 'balanceCents': 14000}]};
    final out = overlayWaiting([o], [wait('a', 1, cents: 14000, guest: 2)]).single;
    expect([for (final g in out['guestChecks'] as List) (g as Map)['balanceCents']], [14000, 0]);
  });

  test('POS off: the payment is kept, the next one counts on it', () async {
    final sent = <Map>[], waiting = <Json>[];
    var keeps = true;
    final mock = MockClient((r) async {
      final body = r.body.isEmpty ? {} : jsonDecode(r.body) as Map;
      Object out = {};
      switch (r.url.pathSegments.last) {
        case 'login':
          out = {'accessToken': 'jwt', 'session': {'status': 'ok', 'username': 'deniz', 'role': 'Personel', 'is_owner': false,
            'has_pin': true, 'grants': ['tables.view', 'payments.take'], 'employee_id': 5, 'permission_version': 3}};
        case 'nohut_staff_state':
          out = {'status': 'ok', 'state': {'employees': [], 'orders': [order(41)], 'waitingOrders': waiting}};
        case 'nohut_enqueue_command':
          sent.add(body['p_payload'] as Map);
          if (keeps) waiting.add(wait('${body['p_request_id']}', 41, cents: (body['p_payload'] as Map)['amountCents'] as int));
          out = {'status': 'accepted', 'request_id': body['p_request_id']};
        case 'nohut_command_status':
          out = {'request_id': body['p_request_id'], 'state': 'pending'};
      }
      return http.Response.bytes(utf8.encode(jsonEncode(out)), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    FlutterSecureStorage.setMockInitialValues({});
    final link = CloudLink(config: CloudConfig(base: Uri.parse('https://nohut-personel.pages.dev'),
        supabase: Uri.parse('https://abc.supabase.co'), publishableKey: 'sb_publishable_${'x' * 24}'),
      client: 'personel', store: _Mem(), http: mock)..pollEvery = Duration.zero;
    final api = NohutApi(client: mock);
    await api.enableCloud('personel', link: link);
    await link.login('deniz', '47302');
    final c = PersonelController(api, StaffNotifications());
    await c.refreshAfterWrite();
    Json pay(int cents) => {'requestId': requestId(), 'expectedRevision': 0, 'staffId': 5, 'action': 'pay', 'orderId': 41,
      'method': 'Kart', 'amountCents': cents, 'confirmed': true, 'printReceipt': false};
    expect(await c.orderAction(pay(10000)), isNull);
    expect(c.waited, true);
    expect(boardDue(c.orders.single), 18000);
    expect(await c.orderAction(pay(18000)), isNull);
    expect(sent.last['expectedOrder'], {'totalCents': 28000, 'paidCents': 10000, 'dueCents': 18000, 'table': 2});
    // A server that does not keep it: never called saved.
    keeps = false;
    expect(await c.orderAction(pay(1)), contains('henüz onaylanmadı'));
    expect(c.waited, false);
  });
}
