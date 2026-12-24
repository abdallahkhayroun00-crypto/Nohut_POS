// The page behind a tap in "Şu Anki Siparişler" (owner 2026-12-24): who took
// the order, and one look for Masa, Gel-Al and online.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/live_orders.dart';
import 'package:nohut_personel/order_sheet.dart';
import 'package:nohut_personel/pos_api.dart' show Json;
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/tr.dart' show AppLang, appLang;

import 'visual/render_harness.dart';

Json table(List<String> staff) => {'id': 1, 'dailyNumber': 7, 'source': 'Masa', 'table': 3, 'totalCents': 32000, 'paidCents': 0, 'dueCents': 32000,
  'createdAt': DateTime.now().toUtc().subtract(const Duration(minutes: 12)).toIso8601String(),
  'batches': [for (final n in staff) {'staff': n, 'lines': [{'name': 'Falafel Dürüm', 'qty': 1, 'price': 160}]}]};
Json online({String? name, String status = 'Picking', int minutes = 9}) => {'source': 'Trendyol Go', 'orderNumber': '900112', 'status': status, 'totalCents': 60000,
  'createdAt': DateTime.now().toUtc().subtract(Duration(minutes: minutes)).toIso8601String(), 'customerNote': 'Servis istiyorum', 'paymentType': 'PAY_WITH_CARD', 'customerName': ?name,
  'lines': [{'name': 'Duble Falafel Dürüm', 'qty': 2, 'unitPriceCents': 20000, 'options': ['Büyük'], 'removed': ['Soğan', 'Turşu'], 'extras': ['Humus']},
    {'name': 'Babagannuş', 'qty': 1, 'unitPriceCents': 20000}]};

Widget host(Widget child) => LangApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme, home: Scaffold(body: child));

void main() {
  setUpAll(loadNohutFonts);
  tearDown(() => appLang.value = AppLang.tr);

  test('who took it: the first name first, everybody once, online the customer', () {
    expect(orderStaff(table(['Deniz', 'Ada', 'Deniz'])), ['Deniz', 'Ada']);
    expect(orderPerson(table(['Deniz', 'Ada'])), 'Deniz');
    expect(orderPerson(table([])), '');
    expect(orderPerson({'source': 'Gel-Al', 'owner': 'Ada'}), 'Ada');
    expect(orderPerson(online(name: 'Ayşe W')), 'Ayşe W');
    expect(orderPerson(online()), '');
  });

  testWidgets('the name is on the card', (t) async {
    await renderScreen(t, 'live-names', host(ListView(padding: const EdgeInsets.all(16), children: [LiveOrdersCard(
      orders: [table(['Deniz', 'Ada']), online(name: 'Ayşe W'), {...online(), 'orderNumber': '900113'}], now: DateTime.now(), onAct: (_, _) {}, onPlatform: (_) {}, onAll: () {})])),
      size: const Size(390, 640));
    expect(find.text('Deniz'), findsOneWidget);
    expect(find.text('Ayşe W'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a bill names who took it and who added to it', (t) async {
    final o = table(['Deniz', 'Ada']);
    await renderScreen(t, 'order-head-local', host(ListView(padding: const EdgeInsets.all(16), children: [
      localOrderHead(o, title: '#7 · Masa 3', total: 32000, due: 32000, late: false, now: DateTime.now())])), size: const Size(390, 260));
    expect(find.text('Siparişi alan'), findsOneWidget);
    expect(tester(t, 'order-person'), 'Deniz');
    expect(find.text('Ada'), findsOneWidget);
  });

  for (final (name, lang, size, mode) in [('tr', AppLang.tr, const Size(390, 760), Brightness.light), ('ar', AppLang.ar, const Size(390, 760), Brightness.light),
    ('fr-320', AppLang.fr, const Size(320, 640), Brightness.light), ('dark', AppLang.tr, const Size(390, 760), Brightness.dark), ('pc', AppLang.tr, const Size(1100, 760), Brightness.light)]) {
    testWidgets('quick window of a table: $name', (t) async {
      appLang.value = lang;
      LiveAct? got;
      final o = {...table(['Deniz', 'Ada']), 'paidCents': 10000, 'dueCents': 22000};
      await renderScreen(t, 'quick-table-$name', host(Builder(builder: (c) => Center(child: TextButton(
        onPressed: () async => got = await showQuickOrder(c, o, now: DateTime.now()), child: const Text('Aç'))))), size: size, brightness: mode,
        before: (t) async { await t.tap(find.byType(TextButton)); await t.pumpAndSettle(); });
      expect(t.takeException(), isNull);
      expect(tester(t, 'order-person'), 'Deniz');
      expect(tester(t, 'order-total'), contains('220,00'));
      for (final b in ['deliver', 'add', 'cash', 'pay', 'open']) { expect(find.byKey(ValueKey('quick-$b')).hitTestable(), findsOneWidget, reason: b); }
      await t.tap(find.byKey(const ValueKey('quick-cash')));
      await t.pumpAndSettle();
      expect(got, LiveAct.cash);
      expect(find.byKey(const ValueKey('quick-order')), findsNothing);
    });
  }

  testWidgets('paid table: close; offline: buttons rest; the cross does nothing else', (t) async {
    var done = false; LiveAct? got;
    Future<void> open(Json o, {bool enabled = true}) async {
      await t.pumpWidget(host(Builder(builder: (c) => Center(child: TextButton(onPressed: () async { got = await showQuickOrder(c, o, now: DateTime.now(), enabled: enabled); done = true; },
        child: const Text('Aç'))))));
      await t.tap(find.text('Aç'));
      await t.pumpAndSettle();
    }
    await open({...table(['Deniz']), 'paidCents': 32000, 'dueCents': 0});
    expect(find.byKey(const ValueKey('quick-pay')), findsNothing);
    await t.tap(find.byKey(const ValueKey('quick-close')));
    await t.pumpAndSettle();
    expect(got, LiveAct.close);
    await open(table(['Deniz']), enabled: false);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('quick-pay'))).onPressed, isNull);
    done = false;
    await t.tap(find.byKey(const ValueKey('quick-x')));
    await t.pumpAndSettle();
    expect((done, got), (true, null));
  });

  testWidgets('a long order scrolls inside the window, the buttons stay', (t) async {
    t.view.physicalSize = const Size(320, 568); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(host(Builder(builder: (c) => TextButton(onPressed: () => showQuickOrder(c, table([for (var i = 0; i < 25; i++) 'Deniz']), now: DateTime.now()), child: const Text('Aç')))));
    await t.tap(find.text('Aç'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('quick-pay')).hitTestable(), findsOneWidget);
  });

  for (final (name, lang, size, mode) in [('tr', AppLang.tr, const Size(390, 760), Brightness.light), ('ar', AppLang.ar, const Size(390, 760), Brightness.light),
    ('fr-320', AppLang.fr, const Size(320, 760), Brightness.light), ('dark', AppLang.tr, const Size(390, 760), Brightness.dark)]) {
    testWidgets('online order: $name', (t) async {
      appLang.value = lang;
      await renderScreen(t, 'online-sheet-$name', host(Builder(builder: (c) => Center(child: TextButton(
        onPressed: () => showPlatformOrder(c, online(name: name == 'dark' ? null : 'Ayşe W', minutes: name == 'dark' ? 25 : 9), cloud: true), child: const Text('Aç'))))), size: size, brightness: mode, before: (t) async { await t.tap(find.byType(TextButton)); await t.pumpAndSettle(); });
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('order-person')), name == 'dark' ? findsNothing : findsOneWidget);
      expect(find.textContaining('400,00'), findsOneWidget);
    });
  }
}

String tester(WidgetTester t, String key) => t.widget<RichText>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(RichText))).text.toPlainText();
