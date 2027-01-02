// Imported Yemeksepeti / Migros days in Genel Bakış (owner 2026-12-21).
// Synthetic names, orders and amounts only. With NOHUT_RENDER_DIR set the
// panel is also rendered to PNG for design review.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/overview_metrics.dart';
import 'package:nohut_falafel_desktop/overview_panel.dart';
import 'package:nohut_falafel_desktop/platform_net.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/workforce.dart';

final now = DateTime.utc(2026, 12, 21, 16); // Mon 19:00 Istanbul

Json seeded() {
  final s = <String, dynamic>{...emptyPosState(),
    'employees': [
      {'id': 2, 'name': 'Demo Usta', 'active': true, 'payHistory': [
        {'effectiveFrom': '2026-11-01', 'payType': 'Saatlik', 'rateCents': 10000, 'setAt': 'a'}]},
      {'id': 3, 'name': 'Demo Kasiyer', 'active': true, 'payHistory': [
        {'effectiveFrom': '2026-11-01', 'payType': 'Saatlik', 'rateCents': 10000, 'setAt': 'a'}]},
    ],
    'shifts': <dynamic>[], 'shiftPlans': <dynamic>[],
  };
  var n = 0;
  void work(int id, String day, String a, String? b) => (s['shifts'] as List).add({
    'id': 'w${n++}', 'employeeId': id, 'source': 'manual', 'breakMinutes': 0,
    'start': instantOf(day, a).toIso8601String(),
    'end': b == null ? null : instantOf(day, b).toIso8601String()});
  for (final (d, a, b) in [('2026-12-14', '12:00', '22:05'), ('2026-12-15', '11:05', '16:00'),
      ('2026-12-17', '11:35', '17:20'), ('2026-12-19', '11:20', '21:55'), ('2026-12-20', '16:10', '22:05')]) {
    work(2, d, a, b);
  }
  for (final (d, a, b) in [('2026-12-15', '16:22', '20:41'), ('2026-12-18', '10:00', '22:07'),
      ('2026-12-20', '10:50', '17:05')]) {
    work(3, d, a, b);
  }
  work(2, '2026-12-21', '11:30', null);
  (s['shiftPlans'] as List).addAll([
    {'id': 'p1', 'employeeId': 2, 'employeeName': 'Demo Usta', 'date': '2026-12-21', 'start': '11:00', 'end': '22:00'},
    {'id': 'p2', 'employeeId': 3, 'employeeName': 'Demo Kasiyer', 'date': '2026-12-22', 'start': '16:00', 'end': '22:00'},
  ]);
  saveManualDailyPlatformSale(s, source: 'Yemeksepeti', day: '2026-12-20', grossCents: 95000,
    orderCount: 2, now: now, importedOrders: [
      {'id': 'YS1', 'time': '13:10', 'grossCents': 40000, 'netCents': null, 'status': 'delivered', 'note': ''},
      {'id': 'YS2', 'time': '19:45', 'grossCents': 55000, 'netCents': null, 'status': 'delivered', 'note': ''},
    ]);
  saveManualDailyPlatformSale(s, source: 'Migros Yemek', day: '2026-12-16', grossCents: 30000,
    orderCount: 1, now: now, importedOrders: [
      {'id': 'MG1', 'time': '18:20', 'grossCents': 30000, 'netCents': null, 'status': 'delivered', 'note': ''},
    ]);
  return s;
}

Future<void> _fonts(WidgetTester t) => t.runAsync(() async {
  final body = FontLoader(NohutBrand.bodyFont)
    ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
    ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
  final heading = FontLoader(NohutBrand.headingFont)
    ..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
  final icons = FontLoader('MaterialIcons')
    ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await Future.wait([body.load(), heading.load(), icons.load()]);
});

Future<void> _shot(WidgetTester t, String name) async {
  final dir = Platform.environment['NOHUT_RENDER_DIR'];
  if (dir == null) return;
  final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
  await t.runAsync(() async {
    final image = await layer.toImage(Offset.zero & t.view.physicalSize);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  });
}

void main() {
  test('Dün % works when yesterday is an imported Yemeksepeti day (sliced by order time)', () {
    final s = seeded();
    // 19:00 Istanbul: YS1 (13:10) counts, YS2 (19:45) does not.
    final y = daySales(s, '2026-12-20', untilMinute: 19 * 60);
    expect(y.channelCents['Yemeksepeti'], 40000);
    expect(y.channelOrders['Yemeksepeti'], 1);
    expect(declarationsComparable(s, '2026-12-20'), isTrue);
    // A manual total without times still blocks the comparison.
    saveManualDailyPlatformSale(s, source: 'Migros Yemek', day: '2026-12-20', grossCents: 10000,
      orderCount: 1, now: now);
    expect(declarationsComparable(s, '2026-12-20'), isFalse);
  });

  test('imported days count in daySales and month to date', () {
    final s = seeded();
    expect(daySales(s, '2026-12-20').channelCents['Yemeksepeti'], 95000);
    expect(daySales(s, '2026-12-16').channelCents['Migros Yemek'], 30000);
    expect(monthToDateSales(s, '2026-12-21').revenueCents, 125000);
  });

  testWidgets('Kanal Dağılımı shows imported platforms for Bu Ay / Bu Hafta', (t) async {
    if (Platform.environment['NOHUT_RENDER_DIR'] != null) await _fonts(t);
    t.view.physicalSize = const Size(1440, 3600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(MaterialApp(theme: NohutBrand.theme(), home: Scaffold(
      backgroundColor: NohutBrand.cream,
      body: SingleChildScrollView(padding: const EdgeInsets.all(20), child: OverviewPanel(
        state: seeded(), businessDay: '2026-12-21', now: now, onNavigate: (_) {})))));
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('channel-mix-row-Yemeksepeti')), findsOneWidget);
    expect(find.byKey(const ValueKey('channel-mix-row-Migros Yemek')), findsOneWidget);
    await _shot(t, 'overview-full');
    // Falafel | Dürüm: the days before with the arrows or a swipe, no further than a week.
    String day() => t.widget<Text>(find.byKey(const ValueKey('overview-kitchen-day'))).data!;
    expect(day(), 'Bugün');
    await t.tap(find.byKey(const ValueKey('overview-kitchen-prev')));
    await t.pump();
    expect(day(), 'Dün');
    await t.fling(find.byKey(const ValueKey('overview-kitchen-card')), const Offset(150, 0), 1000);
    await t.pump();
    expect(day(), 'Cmt 19 Ara');
    await _shot(t, 'overview-kitchen-back');
    for (var i = 0; i < 7; i++) { await t.tap(find.byKey(const ValueKey('overview-kitchen-prev')), warnIfMissed: false); await t.pump(); }
    expect(day(), 'Pzt 14 Ara');
    await t.tap(find.byKey(const ValueKey('channel-mix-week')));
    await t.pump();
    expect(find.byKey(const ValueKey('channel-mix-row-Yemeksepeti')), findsNothing);
    // Last week in the roster, and the sales chart's day view puts orders at their hour.
    await t.tap(find.byKey(const ValueKey('roster-prev')));
    await t.pump();
    expect(find.textContaining('14.12 – 20.12'), findsWidgets);
    await _shot(t, 'overview-lastweek');
  });
  testWidgets('kitchen counters align at desktop and narrow widths; footer switches persist independently', (t) async {
    final directory = Directory.systemTemp.createTempSync('nohut-footer-test-');
    final path = '${directory.path}/pos.sqlite3';
    var store = PosStore(databaseFile: path);
    addTearDown(() {
      store.dispose();
      directory.deleteSync(recursive: true);
    });
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1440, 1000);
    addTearDown(t.view.reset);
    final frame = GlobalKey();
    Future<void> mount() => t.pumpWidget(MaterialApp(
      theme: NohutBrand.theme(),
      home: Scaffold(body: StatefulBuilder(
        key: frame,
        builder: (context, refresh) => SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: OverviewPanel(
            state: store.read().data,
            businessDay: '2026-12-21', now: now, onNavigate: (_) {},
            onEdit: (change) {
              final snap = store.read();
              change(snap.data);
              final ok = store.replace(snap.data, snap.revision).ok;
              refresh(() {});
              return ok;
            },
          ),
        ),
      )),
    ));
    Finder counter(String label) => find.byKey(ValueKey('overview-kitchen-$label'));
    Finder toggle(String name) => find.byKey(ValueKey(name));
    bool enabled(String name) => t.widget<Switch>(toggle(name)).value;
    Future<void> tap(String name) async {
      await t.ensureVisible(toggle(name));
      await t.tap(toggle(name));
      await t.pump();
      expect(t.takeException(), isNull);
    }
    await mount();
    await t.pump();
    expect(t.takeException(), isNull);
    final top = t.getTopLeft(counter('Falafel')).dy;
    for (final name in ['Dürüm', 'Porsiyon', 'Fatte']) {
      expect(t.getTopLeft(counter(name)).dy, closeTo(top, 1));
    }
    expect(enabled('receiptReviewQr'), isTrue);
    expect(enabled('receiptDirectOrderQr'), isFalse);
    await tap('receiptDirectOrderQr');
    expect(enabled('receiptReviewQr'), isTrue);
    expect(enabled('receiptDirectOrderQr'), isTrue);
    await tap('receiptReviewQr');
    expect(enabled('receiptReviewQr'), isFalse);
    expect(enabled('receiptDirectOrderQr'), isTrue);
    await tap('receiptDirectOrderQr');
    expect(enabled('receiptReviewQr'), isFalse);
    expect(enabled('receiptDirectOrderQr'), isFalse);
    await tap('receiptDirectOrderQr');
    store.dispose();
    store = PosStore(databaseFile: path);
    await mount();
    await t.pump();
    expect(enabled('receiptReviewQr'), isFalse);
    expect(enabled('receiptDirectOrderQr'), isTrue);
    expect((store.read().data['settings'] as Map)['receiptDirectOrderQr'], isTrue);
    t.view.physicalSize = const Size(720, 1000);
    await t.pump();
    expect(t.takeException(), isNull);
    expect(t.getTopLeft(counter('Falafel')).dy, closeTo(t.getTopLeft(counter('Dürüm')).dy, 1));
    expect(t.getTopLeft(counter('Porsiyon')).dy, greaterThan(t.getTopLeft(counter('Falafel')).dy));
    expect(t.getTopLeft(counter('Porsiyon')).dy, closeTo(t.getTopLeft(counter('Fatte')).dy, 1));
  });

}
