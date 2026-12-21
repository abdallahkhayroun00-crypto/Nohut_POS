// Yönetici Genel Bakış in the cloud app, laid out like the Windows POS.
// Synthetic orders only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/cloud_overview.dart';
import 'package:nohut_personel/pos_api.dart' show money;
import 'package:nohut_personel/style.dart';

import 'render_harness.dart';

Map<String, dynamic> order(String source, int cents, String at, {bool closed = true, int? table, int? due, String? status}) => {
      'source': source, 'totalCents': cents, 'createdAt': at, 'closed': closed, 'cancelled': false,
      if (table != null) 'table': table, if (due != null) 'dueCents': due, 'dailyNumber': 1,
      if (status != null) 'status': status,
      if (source == 'Masa' || source == 'Gel-Al') 'paidCents': cents - (due ?? 0),
    };

Map<String, dynamic> day(List<Map<String, dynamic>> orders, {int cash = 0, int card = 0, Map<String, dynamic>? totals}) => {
      if (totals != null) 'totals': totals,
      'orders': orders,
      'orderCount': orders.length,
      'openAccounts': orders.where((o) => o['closed'] == false && (o['source'] == 'Masa' || o['source'] == 'Gel-Al')).toList(),
      'cashCents': cash,
      'cardCents': card,
    };

final today = day([
  order('Masa', 42000, '2026-12-19T07:10:00Z'),
  order('Masa', 31500, '2026-12-19T08:40:00Z', closed: false, table: 3, due: 31500),
  order('Gel-Al', 16500, '2026-12-19T08:05:00Z'),
  order('Trendyol Go', 31000, '2026-12-19T08:20:00Z', closed: false, status: 'Picking'),
  order('Yemeksepeti', 22400, '2026-12-19T06:50:00Z', status: 'Delivered'),
  order('Migros Yemek', 18900, '2026-12-19T07:45:00Z', status: 'Delivered'),
], cash: 42000, card: 16500, totals: {'monthCents': 2450000, 'monthOrders': 180, 'openAccountCents': 259500, 'openAccountOrders': 9});
// Yesterday: one order after "now" (09:00 Istanbul = 09:00Z+3) is excluded.
final yesterday = day([
  order('Masa', 36000, '2026-12-18T07:00:00Z'),
  order('Gel-Al', 20000, '2026-12-18T07:30:00Z'),
  order('Trendyol Go', 25000, '2026-12-18T08:00:00Z', closed: false, status: 'Delivered'),
  order('Masa', 99000, '2026-12-18T15:00:00Z'),
]);
final lastWeek = day([order('Masa', 50000, '2026-12-12T07:00:00Z'), order('Yemeksepeti', 30000, '2026-12-12T08:00:00Z', status: 'Delivered')]);

void main() {
  setUpAll(loadNohutFonts);

  test('same-hour comparison cuts later orders', () {
    final y = DaySummary.of(yesterday, untilMinute: 12 * 60);
    expect(y.orders, 3);
    expect(y.total, 81000);
    final t = DaySummary.of(today);
    expect(t.openTables, 1);
    expect(t.unpaid, 31500);
    expect(t.onlineActive, 1);
    // Owner 2026-12-21: only delivered platform orders and paid local amounts.
    expect(t.online, 22400 + 18900);
    expect(t.cents['Masa'], 42000);
    expect(t.total, 42000 + 16500 + 22400 + 18900);
    expect(t.orders, 5);
    expect(t.dayUnpaid, 31500);
    expect(t.dayUnpaidOrders, 1);
    expect(t.monthCents, 2450000);
    expect(t.openAccountCents, 259500);
    expect(DaySummary.of(lastWeek).monthCents, isNull);
  });

  for (final (name, size, mode) in [
    ('phone-light', const Size(412, 2300), Brightness.light),
    ('phone-dark', const Size(412, 2300), Brightness.dark),
    ('tablet', const Size(1280, 1500), Brightness.light),
  ]) {
    testWidgets('cloud Genel Bakış $name', (t) async {
      await renderScreen(
        t,
        'cloud-genel-bakis-$name',
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: NohutStyle.theme,
          darkTheme: NohutStyle.darkTheme,
          home: Scaffold(
            appBar: AppBar(title: const Text('Ana Sayfa')),
            body: ListView(padding: const EdgeInsets.all(16), children: [
              CloudOverview(
                today: today,
                yesterday: yesterday,
                lastWeek: lastWeek,
                now: DateTime.utc(2026, 12, 19, 9),
                onNavigate: (_) {},
              ),
            ]),
          ),
        ),
        size: size,
        brightness: mode,
      );
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('overview-total')), findsOneWidget);
      expect(find.text('ŞU AN'), findsOneWidget);
      expect(find.text('1 / 5'), findsOneWidget);
      expect(find.byKey(const ValueKey('overview-month')), findsOneWidget);
      expect(find.byKey(const ValueKey('overview-open-accounts')), findsOneWidget);
      expect(find.text('Bugün Ödenmemiş'), findsOneWidget);
    });
  }

  testWidgets('channel mix sums Bu Hafta / Bu Ay with imported platform days', (t) async {
    final asked = <String>[];
    await t.pumpWidget(MaterialApp(theme: NohutStyle.theme, home: Scaffold(body: ListView(children: [
      CloudOverview(today: today, now: DateTime.utc(2026, 12, 19, 9), day: '2026-12-19',
        onNavigate: (_) {},
        loadDay: (d) async {
          asked.add(d);
          return d == '2026-12-16'
              ? day([order('Yemeksepeti', 50000, '2026-12-16T10:00:00Z', status: 'Delivered')])
              : null;
        }),
    ]))));
    await t.ensureVisible(find.byKey(const ValueKey('channel-mix-week')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('channel-mix-week')));
    await t.pumpAndSettle();
    expect(asked, ['2026-12-14', '2026-12-15', '2026-12-16', '2026-12-17', '2026-12-18']);
    expect(t.widget<Text>(find.byKey(const ValueKey('channel-mix-total'))).data,
        money(42000 + 16500 + 22400 + 18900 + 50000));
    asked.clear();
    await t.ensureVisible(find.byKey(const ValueKey('channel-mix-month')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('channel-mix-month')));
    await t.pumpAndSettle();
    expect(asked.length, 18);
    expect(mixDays('2026-12-19', MixPeriod.month).first, '2026-12-01');
  });
}
