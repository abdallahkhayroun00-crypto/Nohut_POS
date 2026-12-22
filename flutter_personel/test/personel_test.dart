import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/floor_plan_view.dart';
import 'package:nohut_personel/home.dart';
import 'package:nohut_personel/models.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/style.dart';

void main() {
  test('ordinary order request uses a cloud-compatible UUID', () {
    expect(requestId(), matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
  });
  test('QR pairing only accepts a private restaurant LAN address', () {
    final valid = NohutApi.normalizeQr('http://192.168.1.105:8787/personel');
    expect(valid?.host, '192.168.1.105');
    expect(valid?.port, 8787);
    expect(NohutApi.normalizeQr('https://example.com/personel'), isNull);
    expect(NohutApi.normalizeQr('http://8.8.8.8:8787/personel'), isNull);
    expect(NohutApi.normalizeQr('http://192.168.1.2:8787/evil'), isNull);
    expect(NohutApi.normalizeQr('http://10.12.0.1:8787/personel'), isNotNull);
    expect(NohutApi.normalizeQr('http://172.20.0.5:8787/personel'), isNotNull);
  });

  test('cart line maps to server validated price and employee payload', () {
    final cart = CartEntry({
      'id': 5, 'name': 'Falafel Dürüm', 'price': 140,
    }, qty: 2, note: 'Az acılı', removed: ['Soğan']);
    expect(cart.totalCents, 28000);
    expect(cart.asOrderLine()['expectedPriceCents'], 14000);
    expect(cart.asOrderLine()['removed'], ['Soğan']);
    expect(money(14000), '140,00 ₺');
  });

  testWidgets('native Android phone layout has 5 tabs and Nohut tables',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final c = PersonelController(NohutApi(), StaffNotifications());
    c.state = {
      'employees': [{'id': 1, 'name': 'Ömer', 'active': true}],
      'localMenu': [{'id': 1, 'name': 'Falafel Dürüm', 'price': 140}],
      'orders': <dynamic>[],
    };
    c.online = true;
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: NohutStyle.theme,
      home: StaffHome(controller: c, onUnpair: () {}),
    ));
    expect(find.byType(NavigationBar), findsOneWidget);
    // §24.3: staff open on Ana Sayfa with the quick actions.
    expect(find.text('Hoş geldiniz'), findsOneWidget);
    for (final label in ['Ana Sayfa', 'Masalar', 'Sipariş', 'Siparişler', 'Daha Fazla']) {
      expect(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)), findsOneWidget);
    }
    await tester.tap(find.text('Masalar').last);
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(FloorPlanView), matching: find.text('Masa 1')), findsOneWidget);
    expect(find.descendant(of: find.byType(FloorPlanView), matching: find.text('Masa 5')), findsOneWidget);
    await tester.tap(find.text('Ana Sayfa').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sipariş Al'));
    await tester.pumpAndSettle();
    expect(find.text('Falafel Dürüm'), findsOneWidget);
    await tester.tap(find.byTooltip('Sepete Ekle').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('go-cart')));
    await tester.pumpAndSettle();
    expect(find.text('Sipariş Sepeti'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('add-more')));
    await tester.pumpAndSettle();
    expect(find.text('Falafel Dürüm'), findsOneWidget);
  });

  testWidgets('native Android tablet held upright uses NavigationRail instead of bottom navigation',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1280);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final c = PersonelController(NohutApi(), StaffNotifications());
    c.state = {
      'employees': <dynamic>[],
      'localMenu': <dynamic>[],
      'orders': <dynamic>[],
    };
    c.online = false;
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: NohutStyle.theme,
      home: StaffHome(controller: c, onUnpair: () {}),
    ));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('Siparişler: Trendyol Kabul Et / Hazır and Fiş Yazdır reach the laptop', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final api = _RecordingApi();
    final c = PersonelController(api, StaffNotifications());
    api.next = {
      'employees': [{'id': 1, 'name': 'Ömer', 'active': true}],
      'localMenu': <dynamic>[],
      'tgoCanWrite': true,
      'orders': [{'id': 9, 'source': 'Gel-Al', 'serviceStatus': 'Hazırlanıyor',
        'lines': [{'qty': 1, 'name': 'Ayran', 'price': 35}]}],
      'trendyolGoOrders': [{'orderNumber': 'TG-1', 'packageId': 'pkg-1', 'status': 'Created',
        'totalCents': 14000, 'lines': [{'qty': 2, 'name': 'Falafel'}]}],
    };
    c.state = api.next;
    c.online = true;
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(theme: NohutStyle.theme, home: StaffHome(controller: c, onUnpair: () {})));
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Siparişler')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('#TG-1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('#TG-1'));
    await tester.pumpAndSettle();
    expect(find.text('2 × Falafel'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tgo-accept')));
    await tester.pumpAndSettle();
    expect(api.platform.single['action'], 'accept');
    expect(api.platform.single['packageId'], 'pkg-1');
    api.next['trendyolGoOrders'][0]['status'] = 'Picking';
    await c.refreshAfterWrite();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('#TG-1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('#TG-1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tgo-accept')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tgo-ready')));
    await tester.pumpAndSettle();
    expect(api.platform.last['action'], 'ready');
    // Fiş Yazdır on a local order.
    await tester.ensureVisible(find.byKey(const ValueKey('board-order-9')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('board-order-9')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('print-order')));
    await tester.pumpAndSettle();
    expect(api.actions.single['action'], 'printOrder');
    expect(api.actions.single['orderId'], 9);
    expect(api.actions.single['expectedRevision'], isNotNull,
        reason: 'the laptop rejects an action without the revision the phone saw');
    await tester.ensureVisible(find.byKey(const ValueKey('board-order-9')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('board-order-9')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('deliver-order')));
    await tester.pumpAndSettle();
    expect(api.actions.last['action'], 'status');
    expect(api.actions.last['expectedRevision'], isNotNull);
  });

  testWidgets('Personel takes a cash payment with change and closes the table (owner 2026-12-21)', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final api = _RecordingApi();
    final c = PersonelController(api, StaffNotifications());
    api.next = {
      'employees': [{'id': 1, 'name': 'Test Personel', 'active': true}],
      'localMenu': <dynamic>[],
      'orders': [{'id': 18, 'source': 'Masa', 'table': 3, 'createdAt': DateTime.now().toUtc().toIso8601String(),
        'totalCents': 60000, 'paidCents': 0, 'dueCents': 60000,
        'lines': [{'qty': 2, 'name': '2’li Menü', 'price': 300}]}],
    };
    c.state = api.next;
    c.online = true;
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(theme: NohutStyle.theme, home: StaffHome(controller: c, onUnpair: () {})));
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Siparişler')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('board-order-18')).first);
    await tester.pumpAndSettle();
    expect(find.text('Ödeme Al · 600,00 ₺'), findsOneWidget);
    expect(find.byKey(const ValueKey('close-order')), findsNothing, reason: 'unpaid table cannot be closed');
    await tester.tap(find.byKey(const ValueKey('pay-order')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('pay-received')), '1000');
    await tester.pumpAndSettle();
    expect(find.text('Para üstü: 400,00 ₺'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pay-confirm')));
    await tester.pumpAndSettle();
    final pay = api.actions.single;
    expect(pay['action'], 'pay');
    expect(pay['amountCents'], 60000);
    expect(pay['method'], 'Nakit');
    expect(pay['receivedCents'], 100000);
    expect(pay['confirmed'], true);
    // Paid in full: Hesabı Kapat appears and sends close.
    (api.next['orders'] as List)[0]..['paidCents'] = 60000..['dueCents'] = 0;
    await c.refreshAfterWrite();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('board-order-18')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pay-order')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('close-order')));
    await tester.pumpAndSettle();
    expect(api.actions.last['action'], 'close');
    expect(api.actions.last['orderId'], 18);
  });
}

class _RecordingApi extends NohutApi {
  final platform = <Map<String, dynamic>>[];
  final actions = <Map<String, dynamic>>[];
  Map<String, dynamic> next = {};
  @override
  Future<Map<String, dynamic>> submitPlatform(Map<String, dynamic> payload) async {
    platform.add(payload);
    return {'ok': true};
  }
  @override
  Future<Map<String, dynamic>> submitAction(Map<String, dynamic> payload) async {
    actions.add(payload);
    return {'ok': true};
  }
  @override
  Future<Map<String, dynamic>> bootstrap() async => {'revision': 1, 'state': next, 'serverId': 's'};
}

