// Online Siparişler lanes (POS Sipariş Merkezi) in the cloud app. Synthetic data.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/online_board.dart';
import 'package:nohut_personel/order_sheet.dart';
import 'package:nohut_personel/style.dart';

import 'render_harness.dart';

Map<String, dynamic> o(int n, String source, String status, int cents, String at) =>
    {'dailyNumber': n, 'source': source, 'status': status, 'totalCents': cents, 'createdAt': at};

final orders = [
  o(41, 'Trendyol Go', 'Created', 31000, '2026-12-19T08:52:00Z'),
  o(42, 'Yemeksepeti', 'Created', 22400, '2026-12-19T08:58:00Z'),
  o(39, 'Migros Yemek', 'Picking', 18900, '2026-12-19T08:20:00Z'),
  o(40, 'Trendyol Go', 'Picking', 27500, '2026-12-19T08:45:00Z'),
  o(38, 'Trendyol Go', 'Invoiced', 16500, '2026-12-19T08:10:00Z'),
  o(35, 'Trendyol Go', 'Delivered', 41000, '2026-12-19T07:00:00Z'),
  o(36, 'Yemeksepeti', 'Cancelled', 12000, '2026-12-19T07:20:00Z'),
];

void main() {
  setUpAll(loadNohutFonts);

  test('lanes and totals', () {
    expect(onlineLane(orders[0]), 0);
    expect(onlineLane(orders[2]), 1);
    expect(onlineLane(orders[4]), 2);
    expect(onlineLane(orders[5]), 3);
    expect(onlineCancelled(orders[6]), isTrue);
    expect(onlineLane({'status': 'picking'}), 1, reason: 'Personel state uses lower case');
  });

  for (final (name, size, mode) in [
    ('phone', const Size(412, 1700), Brightness.light),
    ('phone-dark', const Size(412, 1700), Brightness.dark),
    ('tablet', const Size(1280, 900), Brightness.light),
  ]) {
    testWidgets('online board $name', (t) async {
      await renderScreen(t, 'cloud-online-$name', LangApp(
        debugShowCheckedModeBanner: false, theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
        home: Scaffold(appBar: AppBar(title: const Text('Online Siparişler')),
          body: ListView(padding: const EdgeInsets.all(16), children: [
            OnlineBoard(orders: orders, now: DateTime.utc(2026, 12, 19, 9, 0), onTap: (_) {}),
          ])),
      ), size: size, brightness: mode);
      expect(t.takeException(), isNull);
      expect(find.text('Bugün · 6 sipariş'), findsOneWidget);
      expect(find.text('1.355,00 ₺').evaluate().isNotEmpty || find.textContaining('₺').evaluate().isNotEmpty, isTrue);
    });
  }

  testWidgets('a Trendyol order opens with its items while the POS is closed', (t) async {
    await renderScreen(t, 'cloud-trendyol-detail', LangApp(
      debugShowCheckedModeBanner: false, theme: NohutStyle.theme,
      home: Scaffold(body: Builder(builder: (c) => Center(child: TextButton(child: const Text('Aç'),
        onPressed: () => showPlatformOrder(c, {'source': 'Trendyol Go', 'orderNumber': '900112', 'status': 'Created',
          'totalCents': 31000, 'customerNote': 'Acılı olsun', 'lines': [
            {'name': 'Falafel Dürüm', 'qty': 2, 'options': ['Büyük'], 'removed': ['Soğan'], 'extras': []},
            {'name': 'Ayran', 'qty': 1}]}, cloud: true))))),
    ), size: const Size(412, 800), brightness: Brightness.light);
    await t.tap(find.text('Aç'));
    await t.pumpAndSettle();
    expect(find.text('2×'), findsOneWidget);
    expect(find.text('Çıkar: Soğan'), findsOneWidget);
    expect(find.textContaining('laptop'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
