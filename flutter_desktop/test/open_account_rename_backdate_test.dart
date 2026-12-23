// Owner 2026-12-23: correct a name in Açık Hesaplar; write a payment taken on
// an earlier day.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/customer_accounts.dart';
import 'package:nohut_falafel_desktop/group_payments.dart';
import 'package:nohut_falafel_desktop/open_accounts_ui.dart';
import 'package:nohut_falafel_desktop/order_reporting.dart';
import 'package:nohut_falafel_desktop/payment_dialog.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';

final now = DateTime.utc(2026, 12, 23, 8);

Json order(int id, Json? customer, {String at = '2026-12-19T15:00:00.000Z', String? accountDate}) => {
  'id': id, 'source': 'Gel-Al', 'createdAt': at, 'customer': ?customer, 'accountDate': ?accountDate,
  'payments': <dynamic>[], 'events': <dynamic>[], 'guestChecks': <dynamic>[],
  'batches': [{'id': 1, 'lines': [{'name': 'Falafel', 'qty': 1, 'price': 100.0}]}]};

Json seed() => {...emptyPosState(), 'customers': [
    {'id': 7, 'name': 'Ahmet Yanlış', 'phone': '05550000001'}, {'id': 8, 'name': 'Başka', 'phone': '05550000002'}],
  'orders': [
    order(1, {'id': 7, 'name': 'Ahmet Yanlış', 'phone': '05550000001'}),
    order(2, {'id': 7, 'name': 'Ahmet Yanlış', 'phone': '05550000001'}, at: '2026-12-20T18:30:00.000Z'),
    order(3, {'name': 'İsimli', 'phone': ''}),
  ]};

void main() {
  test('rename: the saved customer and all open orders, amounts untouched', () {
    final s = seed();
    renamePickupAccount(s, 'id:7', name: ' Ahmet Doğru ', phone: '05550000001');
    final a = pickupOpenAccounts(s).firstWhere((a) => a.key == 'id:7');
    expect((a.name, a.orders.length, a.dueCents), ('Ahmet Doğru', 2, 20000));
    expect((s['orders'] as List).take(2).map((o) => o['customer']['name']), everyElement('Ahmet Doğru'));
    expect('${(s['orders'] as List).first['events']}', isNot(contains('Ahmet')), reason: 'events go to the cloud, names do not');
    renamePickupAccount(s, 'order:3', name: 'Yeni', phone: '');
    expect(pickupOpenAccounts(s).firstWhere((a) => a.key == 'order:3').name, 'Yeni');
    expect(() => renamePickupAccount(s, 'id:7', name: 'X', phone: '+90 555 000 00 02'), throwsFormatException);
    expect(() => renamePickupAccount(s, 'id:7', name: ' ', phone: ''), throwsFormatException);
    expect(() => renamePickupAccount(s, 'id:99', name: 'X', phone: ''), throwsFormatException);
  });

  test('a payment of 20.12 written on 23.12 belongs to 20.12', () {
    final s = seed(), o = (s['orders'] as List).first as Json;
    recordPayment(o, 4000, 'Kart');
    recordPayment(o, 6000, 'Nakit', receivedCents: 6000);
    final first = '${o['payments'][0]['createdAt']}';
    backdatePayments(o, 1, '2026-12-20', now: now);
    expect(o['payments'][0]['createdAt'], first, reason: 'an earlier payment stays');
    expect(onIstanbulDay(o['payments'][1]['createdAt'], '2026-12-20'), true);
    expect(o['payments'][1]['time'], '12:00');
    expect('${(o['events'] as List).last}', contains('2026-12-23T08:00'));
    expect(() => backdatePayments(o, 1, '2026-12-18', now: now), throwsFormatException);
    expect(() => backdatePayments(o, 1, '2026-12-24', now: now), throwsFormatException);
    // On the order's own day it is never before the order.
    final late = (s['orders'] as List)[1] as Json;
    recordPayment(late, 10000, 'Kart');
    backdatePayments(late, 0, '2026-12-20', now: now);
    expect(DateTime.parse('${late['payments'][0]['createdAt']}').isAfter(DateTime.parse('${late['createdAt']}')), true);
    expect(earliestPaymentDay(order(4, null, accountDate: '2026-12-15')), '2026-12-15');
  });

  test('the whole account paid on an earlier day', () {
    final s = seed();
    recordCombinedPickupPayment(s, orderIds: [1, 2], amountCents: 20000, method: 'Nakit', receivedCents: 20000,
      cashCents: 20000, transactionId: 'gel-al-1', paidDay: '2026-12-20');
    for (final o in (s['orders'] as List).take(2)) {
      expect(onIstanbulDay(o['payments'][0]['createdAt'], '2026-12-20'), true);
    }
    expect(onIstanbulDay((s['combinedPayments'] as List).single['createdAt'], '2026-12-20'), true);
    final untouched = seed();
    expect(() => recordCombinedPickupPayment(untouched, orderIds: [1, 2], amountCents: 20000, method: 'Kart',
      paidDay: '2026-12-19'), throwsFormatException, reason: 'order 2 is of 20.12');
    expect(((untouched['orders'] as List).first['payments'] as List), isEmpty);
  });

  testWidgets('the name button and the day of the payment', (t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    (String, String, String)? renamed;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: OpenAccountsPanel(state: seed(),
      onOpenOrder: (_) {}, onPayOrder: (_) {}, onPayAccount: (_) {}, onLinkCustomer: (_, _, _, _) {},
      onPrintAccount: (_) {}, onRename: (k, n, p) => renamed = (k, n, p))))));
    await t.tap(find.text('Ahmet Yanlış'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('account-rename-id:7')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('account-name')), 'Ahmet Doğru');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('account-name-save')));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    expect(renamed, ('id:7', 'Ahmet Doğru', '05550000001'));

    final day = ValueNotifier<String?>(null);
    final first = istanbulDay(DateTime.now().subtract(const Duration(days: 5)));
    await t.pumpWidget(MaterialApp(home: Scaffold(body: PaymentEntryDialog(dueCents: 100, orderNumber: '1', paidDay: day, firstDay: first))));
    await t.ensureVisible(find.byKey(const ValueKey('payment-yesterday')));
    await t.tap(find.byKey(const ValueKey('payment-yesterday')));
    await t.pump();
    expect(day.value, istanbulDay(DateTime.now().subtract(const Duration(days: 1))));
    expect(find.byKey(const ValueKey('payment-day-note')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('payment-today')));
    await t.pump();
    expect(day.value, isNull);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: PaymentEntryDialog(key: UniqueKey(), dueCents: 100, orderNumber: '1',
      paidDay: day, firstDay: istanbulDay(DateTime.now())))));
    expect(find.byKey(const ValueKey('payment-today')), findsNothing, reason: "today's order asks nothing");
  });
}
