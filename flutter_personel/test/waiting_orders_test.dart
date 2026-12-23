import 'dart:convert';

import 'package:flutter/material.dart' hide Action;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/cloud_link.dart' hide Json;
import 'package:nohut_personel/cloud_session.dart';
import 'package:nohut_personel/main.dart' show NohutPersonelApp;
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/tables_board.dart';
import 'package:nohut_personel/waiting_orders.dart';

import 'visual/render_harness.dart';
import 'walkthrough/synthetic_cloud.dart';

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

  group('orders', () {
    const menu = [<String, dynamic>{'id': 7, 'name': 'Falafel Dürüm'}];
    Json ask(String id, String action, {int? order, int table = 3, String state = 'waiting'}) => {
      'requestId': id, 'action': action, 'orderId': order, 'source': 'Masa', 'table': table, 'by': 'Deniz', 'state': state, 'issuedAt': '2026-12-23T12:00:00Z',
      'lines': [
        {'productId': 7, 'qty': 2, 'expectedPriceCents': 14500, 'adjustmentCents': 500, 'note': '', 'removed': <String>[]},
        {'customItem': true, 'name': 'Özel', 'qty': 1, 'unitPriceCents': 5000}]};

    test('a new order is on every phone while it waits, with its amount', () {
      final o = overlayWaiting([], [ask('n', 'create'), ask('no', 'create', state: 'refused')], products: menu).single;
      expect((o['table'], o['totalCents'], boardDue(o), o['id'] is int), (3, 35000, 35000, false));
      expect(boardStatus(o).$1, 'Kasayı bekliyor');
      expect(boardItems(o), contains('2× Falafel Dürüm'));
      expect(refusedOrders([ask('n', 'create'), ask('no', 'create', state: 'refused')]).single['requestId'], 'no');
    });

    test('added products raise the bill, and a payment after them counts on it', () {
      final base = {...order(1), 'batches': [{'id': 1, 'lines': [{'key': '1:0', 'name': 'Humus', 'qty': 1, 'price': 280.0}]}]};
      final o = overlayWaiting([base], [ask('a', 'add', order: 1), wait('p', 1, cents: 63000)], products: menu).single;
      expect((o['totalCents'], o['paidCents'], o['dueCents'], o['waitingItems']), (63000, 63000, 0, 3));
      final off = overlayWaiting([{...base, 'discount': {'percent': 10}, 'totalCents': 25200, 'dueCents': 25200}], [ask('a', 'add', order: 1)], products: menu).single;
      expect(off['totalCents'], 56700, reason: 'the discount follows the products');
    });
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

  testWidgets('POS off: the cart is sent, emptied, and the table shows the order', (t) async {
    t.view.physicalSize = const Size(412, 2600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    FlutterSecureStorage.setMockInitialValues({});
    final cloud = SyntheticCloud()..posOff = true, link = cloud.link('personel')..pollEvery = Duration.zero;
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
        await t.pump(const Duration(milliseconds: 120));
      }
    }
    await t.runAsync(() => link.login('syn-personel', '47302'));
    await t.pumpWidget(RepaintBoundary(key: shotKey, child: NohutPersonelApp(cloud: link, onSignOut: () {})));
    await settle();
    // Gel-Al 42: "Ürün Ekle" asks nothing about the customer again.
    final pickup = 42;
    await t.tap(find.byKey(ValueKey('live-add-$pickup')));
    await settle();
    await t.tap(find.byKey(const ValueKey('product-add-1')));
    await settle();
    await t.tap(find.byKey(const ValueKey('go-cart')));
    await settle();
    expect(find.byKey(const ValueKey('service-mode')), findsNothing);
    expect(find.byKey(const ValueKey('cart-addition-hint')), findsOneWidget);
    await shot(t, 'cart-gel-al-add');
    await t.tap(find.byKey(const ValueKey('cart-send')));
    await settle();
    await settle();
    final sent = cloud.commands.single;
    expect(sent['p_action'], 'add_order_items');
    expect(sent['p_payload'], allOf(containsPair('orderId', pickup), containsPair('source', 'Gel-Al'), isNot(contains('customer')), isNot(contains('serviceMode'))));
    expect(find.text('Sipariş kaydedildi ✓ Kasa açılınca işlenir.'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
