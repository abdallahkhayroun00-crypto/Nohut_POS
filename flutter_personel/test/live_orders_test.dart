// "Şu Anki Siparişler" on the home page (owner 2026-12-23): Masa, Gel-Al and
// online together, with Ürün Ekle, Ödeme Al and Kapat on the row.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/live_orders.dart';
import 'package:nohut_personel/main.dart' show NohutPersonelApp;
import 'package:nohut_personel/manager_main.dart' show NohutOwnerApp;
import 'package:nohut_personel/open_accounts.dart';
import 'package:nohut_personel/pos_api.dart' show Json;
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/tr.dart' show AppLang, appLang;

import 'visual/render_harness.dart';
import 'walkthrough/synthetic_cloud.dart';

final now = DateTime.utc(2026, 12, 23, 11);
String ago(int minutes) => now.subtract(Duration(minutes: minutes)).toIso8601String();

Json local(int id, String source, int total, int minutes, {int? table, int paid = 0, String? name, bool closed = false}) => {
  'id': id, 'dailyNumber': id, 'source': source, 'table': ?table, 'totalCents': total, 'paidCents': paid, 'dueCents': total - paid,
  'createdAt': ago(minutes), 'closed': closed, 'customerName': ?name,
  'batches': [{'lines': [{'name': 'Falafel Dürüm', 'qty': 2}, {'name': 'Ayran', 'qty': 1}]}]};
Json online(String no, String status, int minutes, {String? source}) => {
  'orderNumber': no, 'packageId': no, 'status': status, 'totalCents': 31000, 'createdAt': ago(minutes), 'source': ?source,
  'lines': [{'name': 'Vegan Dürüm', 'qty': 1}]};

final masa = local(1, 'Masa', 32000, 25, table: 3), paid = local(2, 'Masa', 20000, 95, table: 5, paid: 20000);
final gelAl = local(3, 'Gel-Al', 18000, 8), oldCredit = local(4, 'Gel-Al', 9000, 3000, name: 'Örnek Esnaf'),
    newCredit = local(5, 'Gel-Al', 7000, 5, name: 'Örnek Esnaf');

Widget app(List<Json> orders, {void Function(Json, LiveAct)? onAct, ValueChanged<Json>? onPlatform, bool enabled = true, int limit = 4}) =>
  LangApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
    home: Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [LiveOrdersCard(orders: orders, now: now, enabled: enabled,
      limit: limit, onAct: onAct ?? (_, _) {}, onPlatform: onPlatform ?? (_) {}, onAll: () {})])));

void main() {
  setUpAll(loadNohutFonts);
  tearDown(() => appLang.value = AppLang.tr);

  List<Json> all() => liveOrders(now: now,
    orders: [masa, paid, gelAl, oldCredit, newCredit, local(6, 'Masa', 100, 5, table: 1, closed: true)],
    platforms: [online('900', 'Created', 6), online('901', 'Delivered', 60), online('902', 'Cancelled', 50), online('903', 'Picking', 12)],
    accounts: [OpenAccount(name: 'Örnek Esnaf', orders: [oldCredit, newCredit], posDueCents: 16000, anyOrderId: 4)]);

  test('what is open now, oldest first; an old veresiye and finished orders stay out', () {
    expect([for (final o in all()) o['id'] ?? o['orderNumber']], [2, 1, '903', 3, '900', 5]);
    expect(all().firstWhere((o) => o['orderNumber'] == '900')['source'], 'Trendyol Go');
  });

  testWidgets('every button acts on its own order', (t) async {
    final acts = <(Object?, LiveAct)>[], seen = <Object?>[];
    await renderScreen(t, 'live-orders', app(all(), limit: 9, onAct: (o, a) => acts.add((o['id'], a)), onPlatform: (o) => seen.add(o['orderNumber'])),
        size: const Size(390, 1200));
    Future<void> tap(String key) async { await t.tap(find.byKey(ValueKey(key))); await t.pump(); }
    await tap('live-add-1');
    await tap('live-pay-1');
    await tap('live-pay-3');
    await tap('live-close-2');
    await tap('live-order-1');
    await tap('live-order-900');
    expect(acts, [(1, LiveAct.add), (1, LiveAct.pay), (3, LiveAct.pay), (2, LiveAct.close), (1, LiveAct.open)]);
    expect(seen, ['900']);
    expect(find.text('2× Falafel Dürüm, 1× Ayran'), findsWidgets);
    expect(find.text('1× Vegan Dürüm'), findsNWidgets(2));
    // Gel-Al takes money only; a paid table is closed, not paid again.
    expect(find.byKey(const ValueKey('live-add-3')), findsNothing);
    expect(find.byKey(const ValueKey('live-pay-2')), findsNothing);
    await tap('live-only-Online');
    expect(find.byKey(const ValueKey('live-order-1')), findsNothing);
    expect(find.byKey(const ValueKey('live-order-903')), findsOneWidget);
    await tap('live-only-Online');
    expect(find.byKey(const ValueKey('live-order-1')), findsOneWidget);
  });

  testWidgets('offline the buttons wait; empty offers a new order', (t) async {
    await renderScreen(t, 'live-orders-offline', app([masa], enabled: false), size: const Size(390, 400));
    expect(t.widget<ButtonStyleButton>(find.byKey(const ValueKey('live-pay-1'))).onPressed, isNull);
    await renderScreen(t, 'live-orders-empty', app([]), size: const Size(390, 300));
    expect(find.text('Şu an açık sipariş yok.'), findsOneWidget);
  });

  for (final (name, lang, size, mode) in [
    ('ar', AppLang.ar, const Size(390, 900), Brightness.light), ('fr-320', AppLang.fr, const Size(320, 900), Brightness.light),
    ('dark', AppLang.tr, const Size(390, 900), Brightness.dark)]) {
    testWidgets('looks right: $name', (t) async {
      appLang.value = lang;
      await renderScreen(t, 'live-orders-$name', app(all()), size: size, brightness: mode);
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('live-more')), findsOneWidget);
    });
  }

  // Both apps against the synthetic cloud: the button opens the right step and
  // the command that leaves the phone is for that order.
  for (final role in ['personel', 'yonetici']) {
    testWidgets('$role: pay and add from the home page', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      t.view.physicalSize = const Size(412, 2600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      Future<void> settle() async {
        for (var i = 0; i < 8; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
          await t.pump(const Duration(milliseconds: 120));
        }
      }
      Future<SyntheticCloud> open() async {
        await t.pumpWidget(const SizedBox());
        final cloud = SyntheticCloud()..staffEdits = true;
        final link = cloud.link(role)..pollEvery = Duration.zero;
        await t.runAsync(() => link.login('syn-$role', '47302'));
        await t.pumpWidget(RepaintBoundary(key: shotKey, child: role == 'personel' ? NohutPersonelApp(key: UniqueKey(), cloud: link, onSignOut: () {})
            : NohutOwnerApp(key: UniqueKey(), cloud: link, onSignOut: () {})));
        await settle();
        return cloud;
      }
      final cloud = await open();
      expect(find.byKey(const ValueKey('live-orders')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('live-pay-41')));
      await settle();
      await t.tap(find.byKey(const ValueKey('pay-confirm')));
      await settle();
      await settle();
      final sent = cloud.commands.single;
      expect('$sent', allOf(contains('41'), contains('32000')));
      await open();
      await t.tap(find.byKey(const ValueKey('live-add-43')));
      await settle();
      expect(find.textContaining('Falafel Dürüm'), findsWidgets);

      // − / + in the order: collected, then one command per changed line, each
      // with the amounts Nohut POS has at that moment.
      final edits = await open();
      await t.tap(find.byKey(const ValueKey('live-order-41')));
      await settle();
      await t.tap(find.byKey(const ValueKey('qty-more-l1')));
      await t.tap(find.byKey(const ValueKey('qty-more-l1')));
      await t.tap(find.byKey(const ValueKey('qty-less-l2')));
      await settle();
      expect(edits.commands, isEmpty);
      expect(find.byKey(const ValueKey('pay-order')), findsNothing, reason: 'never paid on the old amount');
      if (role == 'personel') await shot(t, 'order-stepper');
      await t.tap(find.byKey(const ValueKey('save-counts')));
      for (var i = 0; i < 4; i++) await settle();
      final sent2 = [for (final c in edits.commands) c['p_payload'] as Map];
      expect([for (final p in sent2) (p['key'], p['qty'])], [('l1', 4), ('l2', 0)]);
      expect((sent2[0]['expectedOrder'] as Map)['totalCents'], 32000);
      expect((sent2[1]['expectedOrder'] as Map)['totalCents'], 60000);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }
}
