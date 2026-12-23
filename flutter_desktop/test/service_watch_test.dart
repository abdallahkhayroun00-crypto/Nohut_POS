import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/floor_plan.dart';
import 'package:nohut_falafel_desktop/internet_state.dart';
import 'package:nohut_falafel_desktop/pos_check.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/service_watch.dart';

final now = DateTime.utc(2026, 12, 22, 12);
String ago(int m) => now.subtract(Duration(minutes: m)).toIso8601String();
Json order(int id, {String source = 'Gel-Al', int minutes = 30, String service = 'Hazırlanıyor', Json more = const {}}) => {
  'id': id, 'dailyNumber': id, 'source': source, 'table': source == 'Masa' ? id : 0, 'createdAt': ago(minutes),
  'serviceStartedAt': ago(minutes), 'serviceStatus': service, 'closed': false, 'cancelled': false,
  'payments': <Json>[], 'batches': [{'id': 1, 'lines': [{'id': 1, 'name': 'Falafel Dürüm', 'qty': 1, 'price': 140}]}], ...more,
};

void main() {
  test('only orders still being prepared are late, forgotten ones are not', () {
    final state = <String, dynamic>{
      'orders': [
        order(1, minutes: 19), order(2, minutes: 21), order(3, minutes: 40, service: 'Teslim Edildi'),
        order(4, minutes: 40, more: {'cancelled': true}), order(5, minutes: 40, more: {'closed': true}),
        order(6, minutes: 200), order(7, source: 'Masa', minutes: 25),
        // Products added five minutes ago: a new wait.
        order(8, minutes: 60, more: {'serviceStartedAt': ago(5)}),
      ],
      'trendyolGoOrders': [
        {'packageId': 'a', 'orderCode': '77', 'status': 'Picking', 'createdAt': ago(26)},
        {'packageId': 'b', 'status': 'Invoiced', 'createdAt': ago(50)},
        {'packageId': 'c', 'status': 'Created', 'createdAt': ago(50), 'testPackage': true},
      ],
    };
    expect(lateOrders(state, now).map((i) => i.title), ['Trendyol Go #77', 'Masa 7', 'Gel-Al #0002']);
    state['settings'] = {'lateOrderMinutes': 40, 'lateOnlineMinutes': 30};
    expect(lateOrders(state, now), isEmpty);
    state['settings'] = {'lateOrderAlert': false};
    expect(lateOrders(state, now), isEmpty);
  });

  test('each late order rings once; a hidden one stays hidden until new products', () {
    final watch = ServiceWatch(), o = order(2, minutes: 25);
    final state = <String, dynamic>{'orders': [o]};
    expect(watch.fresh(state, now), hasLength(1));
    expect(watch.fresh(state, now), isEmpty);
    watch.hide(watch.visible(state, now).single);
    expect(watch.visible(state, now), isEmpty);
    o['serviceStartedAt'] = ago(22);
    expect(watch.fresh(state, now), hasLength(1));
  });

  test('table colours follow the owner limits; paid tables stay blue', () {
    final o = order(3, source: 'Masa', minutes: 95, service: 'Teslim Edildi');
    const l = WatchLimits();
    expect([59, 60, 89, 90].map((m) => tableHeat(l, m)), [0, 1, 1, 2]);
    expect(TableTone.of(o, heat: 1), TableTone.slow);
    expect(TableTone.of(o, heat: 2), TableTone.long);
    expect(longTables({'orders': [o]}, now).single.title, 'Masa 3');
    expect(longTables({'orders': [o], 'settings': {'tableTimeAlert': false}}, now), isEmpty);
    final paid = {...o, 'payments': [{'id': 1, 'amount': 140, 'method': 'Nakit'}]};
    expect(orderDueCents(paid), 0);
    expect(TableTone.of(paid, heat: 2), TableTone.paid);
    expect(longTables({'orders': [paid]}, now), isEmpty);
    // Red earlier than orange makes no sense: both start together.
    expect(WatchLimits.of({'settings': {'tableWarnMinutes': 90, 'tableLongMinutes': 60}}).long, 90);
  });

  Widget app(Widget child) => MaterialApp(theme: NohutBrand.theme(), home: Scaffold(body: child));

  testWidgets('the banner: open, deliver, hide', (t) async {
    final done = <String>[];
    final items = [
      WatchItem(key: 'x', title: 'Gel-Al #2', minutes: 25, order: order(2)),
      WatchItem(key: 'y', title: 'Masa 3', minutes: 95, order: order(3), table: true),
    ];
    await t.pumpWidget(app(ServiceWatchBanner(items: items, onOpen: (i) => done.add('open ${i.key}'),
      onDelivered: (i) => done.add('done ${i.key}'), onHide: (i) => done.add('hide ${i.key}'))));
    expect(find.text('1 sipariş gecikti'), findsOneWidget);
    expect(find.byKey(const ValueKey('watch-done-y')), findsNothing);
    await t.tap(find.byKey(const ValueKey('watch-open-x')));
    await t.tap(find.byKey(const ValueKey('watch-done-x')));
    await t.tap(find.byKey(const ValueKey('watch-hide-y')));
    expect(done, ['open x', 'done x', 'hide y']);
  });

  testWidgets('the settings write each limit', (t) async {
    final saved = <String, Object>{};
    await t.pumpWidget(app(SingleChildScrollView(child: ServiceWatchSettings(state: const {}, save: (k, v) => saved[k] = v))));
    await t.tap(find.byKey(const ValueKey(tableWarnMinutesKey)));
    await t.pumpAndSettle();
    await t.tap(find.text('45 dk').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey(lateOrderAlertKey)));
    expect(saved, {tableWarnMinutesKey: 45, lateOrderAlertKey: false});
  });

  testWidgets('internet chip: one lost packet is not an outage', (t) async {
    final answers = [true, false, true, false, false];
    final net = InternetState(probe: () async => answers.removeAt(0));
    addTearDown(net.dispose);
    await t.pumpWidget(app(InternetChip(internet: net, onDetails: () {})));
    expect(find.byKey(const ValueKey('internet-chip')), findsNothing);
    await net.check();
    await t.pump();
    expect(find.text('İnternet var'), findsOneWidget);
    unawaited(net.check());
    await t.pump(const Duration(seconds: 3));
    expect(find.text('İnternet var'), findsOneWidget);
    unawaited(net.check());
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(find.text('İnternet yok'), findsOneWidget);
  });

  testWidgets('check everything: right, wrong, thrown and not set up', (t) async {
    var opened = false;
    await t.pumpWidget(app(PosCheckDialog(checks: [
      PosCheck('a', 'Yazıcı', Icons.print, () async => throw const FormatException('Yazıcı yok'), open: () => opened = true),
      PosCheck('b', 'Ses', Icons.volume_up, () async => (ok: true, text: 'Çalındı')),
      PosCheck('c', 'Bulut', Icons.cloud, () async => (ok: null, text: 'Kapalı')),
    ])));
    await t.pumpAndSettle();
    expect(find.text('1 konu ilgi istiyor'), findsOneWidget);
    expect(find.text('Yazıcı yok'), findsOneWidget);
    await t.tap(find.text('Aç'));
    expect(opened, isTrue);
  });
}
