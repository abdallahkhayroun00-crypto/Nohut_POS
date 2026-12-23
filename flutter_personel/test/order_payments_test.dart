// Taking payment on a phone like on Nohut POS, and the detailed alert card.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/event_alert.dart';
import 'package:nohut_personel/home.dart';
import 'package:nohut_personel/order_payments.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/waiting_orders.dart';

import 'visual/render_harness.dart';

class _Api extends NohutApi {
  Json next = {};
  final actions = <Json>[];
  @override
  bool get paired => true;
  @override
  Future<Json> bootstrap() async => {'revision': 1, 'state': next};
  @override
  Future<Json> refreshSession() async => {};
  @override
  Future<List<Json>> notificationFeed() async => [];
  @override
  Future<Json> submitAction(Json payload) async { actions.add(payload); return {'ok': true}; }
}

Json _order({List<Json> guests = const [], int paid = 0}) => {
  'id': 18, 'source': 'Masa', 'table': 3, 'createdAt': DateTime.now().toUtc().toIso8601String(),
  'totalCents': 32000, 'paidCents': paid, 'dueCents': 32000 - paid, 'guestChecks': guests,
  'batches': [{'id': 1, 'lines': [
    {'key': '1:0', 'qty': 2, 'name': 'Falafel Dürüm', 'price': 140, 'note': 'Acılı', 'removed': ['Soğan']},
    {'key': '1:1', 'qty': 1, 'name': 'Ayran', 'price': 40, 'note': '', 'removed': <String>[]}]}]};

void main() {
  setUpAll(loadNohutFonts);

  test('Lines use the POS keys; voided lines still count and shares are subtracted', () {
    final lines = billLines({'batches': [{'id': 7, 'lines': [
      {'name': 'A', 'qty': 1, 'price': 10, 'voided': true}, {'name': 'B', 'qty': 2, 'price': 50}]}],
      'guestChecks': [{'id': 1, 'allocations': [{'key': '7:1', 'cents': 5000}]}]});
    expect(lines.single.key, '7:1');
    expect(lines.single.left, 5000);
    expect(billDiscounted({..._order(), 'totalCents': 16000}), true);
    // An older server without the note: the line is not offered for editing,
    // because saving would erase it.
    expect(billLines({'batches': [{'id': 1, 'lines': [{'key': '1:0', 'qty': 1, 'price': 1}]}]}).single.editable, false);
  });

  Future<(_Api, PersonelController)> open(WidgetTester t, Json order) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = _Api(), c = PersonelController(api, StaffNotifications());
    api.next = {'employees': [{'id': 1, 'name': 'Test Personel', 'active': true}], 'localMenu': <dynamic>[],
      'orders': [order, {..._order(), 'id': 19, 'table': 4}]};
    c.state = api.next;
    c.online = true;
    addTearDown(c.dispose);
    await t.pumpWidget(RepaintBoundary(key: shotKey, child: MaterialApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme,
      home: StaffHome(controller: c, onUnpair: () {}))));
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Siparişler')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('board-order-18')).first);
    await t.pumpAndSettle();
    return (api, c);
  }
  Future<void> tap(WidgetTester t, String key) async {
    await t.ensureVisible(find.byKey(ValueKey(key)));
    await t.tap(find.byKey(ValueKey(key)));
    await t.pumpAndSettle();
  }

  testWidgets('A waiting payment and a refused one are shown on the order', (t) async {
    Json sent(String id, int cents, String state) => {'requestId': id, 'orderId': 18, 'action': 'pay', 'amountCents': cents,
      'method': 'Kart', 'by': 'Mohammed Test', 'state': state};
    await open(t, overlayWaiting([_order()], [sent('no', 5000, 'refused'), sent('a', 14500, 'waiting')]).single);
    expect(find.text('Ödeme Al · 175,00 ₺'), findsOneWidget);
    expect(find.text('145,00 ₺ Kart · Mohammed Test · Kasa açılınca işlenir'), findsOneWidget);
    expect(find.byKey(const ValueKey('refused-payment')), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.byKey(const ValueKey('refused-payment')));
    await t.pumpAndSettle();
    await shot(t, 'odeme-0-bekleyen');
  });

  testWidgets('Cash and card together', (t) async {
    final (api, _) = await open(t, _order());
    await shot(t, 'odeme-1-siparis');
    await tap(t, 'pay-order');
    await t.tap(find.text('Karışık'));
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('pay-confirm'))).onPressed, isNull);
    await t.enterText(find.byKey(const ValueKey('pay-cash-part')), '320');
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('pay-confirm'))).onPressed, isNull, reason: 'all cash is not mixed');
    await t.enterText(find.byKey(const ValueKey('pay-cash-part')), '100');
    await t.pumpAndSettle();
    expect(find.text('Nakit 100,00 ₺ · Kart 220,00 ₺'), findsOneWidget);
    await shot(t, 'odeme-2-karisik');
    await tap(t, 'pay-confirm');
    expect(api.actions.single, containsPair('action', 'payMixed'));
    expect(api.actions.single, containsPair('cashCents', 10000));
    expect(api.actions.single, containsPair('amountCents', 32000));
    expect(api.actions.single.containsKey('method'), false, reason: 'the server refuses unknown fields');
  });

  testWidgets('Paying chosen products, then their slip', (t) async {
    final (api, _) = await open(t, _order());
    await tap(t, 'pay-products');
    await tap(t, 'share-more-1:0');
    await tap(t, 'share-more-1:1');
    await shot(t, 'odeme-3-urun-sec');
    await tap(t, 'shares-pay');
    await tap(t, 'pay-confirm');
    expect(api.actions.first['action'], 'payProducts');
    expect(api.actions.first['shares'], {'1:0': 14000, '1:1': 4000});
    expect(api.actions.first['amountCents'], 18000);
    expect(api.actions.first.containsKey('printReceipt'), false);
    expect(api.actions.last['action'], 'printProductPayment');
    expect(api.actions.last['paymentId'], api.actions.first['requestId']);
  });

  testWidgets('Splitting the bill and paying one person', (t) async {
    final (api, _) = await open(t, _order());
    api.next = {...api.next, 'orders': [_order(guests: [
      {'id': 1, 'name': 'Kişi 1', 'balanceCents': 16000, 'allocations': [{'key': '1:0', 'cents': 16000}]},
      {'id': 2, 'name': 'Kişi 2', 'balanceCents': 12000, 'allocations': [{'key': '1:0', 'cents': 12000}]}])]};
    await tap(t, 'split-bill');
    await tap(t, 'split-equal');
    expect(api.actions.single, allOf(containsPair('action', 'splitEqual'), containsPair('count', 2)));
    expect(find.text('Öde · 160,00 ₺'), findsOneWidget, reason: 'the sheet stays open with the split bill');
    await shot(t, 'odeme-4-hesap-bol');
    await tap(t, 'assign-1:1');
    await t.tap(find.text('Kişi 2').last);
    await t.pumpAndSettle();
    expect(api.actions.last, allOf(containsPair('action', 'allocate'), containsPair('guestId', 2), containsPair('cents', 4000)));
    await tap(t, 'guest-pay-1');
    await tap(t, 'pay-confirm');
    expect(api.actions.last, allOf(containsPair('action', 'pay'), containsPair('guestId', 1), containsPair('amountCents', 16000)));
  });

  testWidgets('Moving to a free table only; correcting a line keeps its details', (t) async {
    final (api, _) = await open(t, _order());
    await tap(t, 'move-table');
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('move-to-4'))).onPressed, isNull);
    await tap(t, 'move-to-2');
    expect(api.actions.last, allOf(containsPair('action', 'move'), containsPair('table', 2)));
    await t.tap(find.byKey(const ValueKey('board-order-18')).first);
    await t.pumpAndSettle();
    await tap(t, 'bill-line-1:0');
    await tap(t, 'line-more');
    await tap(t, 'line-save');
    expect(api.actions.last, allOf(containsPair('action', 'editLine'), containsPair('qty', 3), containsPair('note', 'Acılı')));
    expect(api.actions.last['removed'], ['Soğan']);
  });

  const order = '2× Falafel Dürüm\n– Büyük\n– Çıkar: Soğan\nNot: Acılı olsun\n1× Ayran\n1× Humus Tabağı\nToplam 485,00 ₺ · Test Personel';
  test('The alert text is read back; the sender is recognised', () {
    final b = AlertBody.parse(order);
    expect(b.items.map((i) => i.qty), ['2', '1', '1']);
    expect(b.items.first.details, ['Büyük', 'Çıkar: Soğan', 'Not: Acılı olsun']);
    expect((b.total, b.who), ('485,00 ₺', 'Test Personel'));
    expect(b.summary, '2× Falafel Dürüm, 1× Ayran, 1× Humus Tabağı');
    expect(AlertBody.sentBy(order, 'Test Personel'), true);
    expect(AlertBody.sentBy('Test Personel', 'Test Personel'), true);
    expect(AlertBody.sentBy(order, 'Personel'), false);
    expect(AlertBody.parse('1× <b>x</b>').html, contains('&lt;b&gt;'));
    expect(AlertBody.parse('4.5 ★ Çok iyi\n– Falafel').stars, 4.5);
    expect(AlertBody.parse('Giriş 10:00. Çıktıysanız yazın.').text.single, 'Giriş 10:00. Çıktıysanız yazın.');
  });

  for (final (name, event) in [
    ('masa', {'category': 'order.table', 'title': 'Yeni sipariş · Masa 3', 'body': order}),
    ('trendyol', {'category': 'order.platform', 'title': 'Trendyol Go · Yeni sipariş 900112', 'body':
      '2× Falafel Dürüm\n– Büyük\n– Ekstra: Humus\n1× Ayran\nMüşteri notu: Kapıyı çalmayın lütfen\nToplam 310,00 ₺ · Teslimat'}),
    ('yorum', {'category': 'review', 'title': 'Yeni Yorum · Trendyol Go', 'body': '4.5 ★ Çok lezzetliydi, elinize sağlık.\n– Falafel Dürüm, Ayran'}),
  ]) {
    testWidgets('Alert card: $name', (t) async {
      t.view.physicalSize = const Size(412, 760);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(RepaintBoundary(key: shotKey, child: MaterialApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme,
        home: Scaffold(body: ColoredBox(color: Colors.black38, child: Center(child: EventPopup(event: event, more: 1)))))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('event-popup-open')), findsOneWidget);
      await shot(t, 'bildirim-$name');
    });
  }
}
