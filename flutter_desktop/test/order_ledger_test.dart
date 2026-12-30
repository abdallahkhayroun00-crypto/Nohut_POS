// Tüm Siparişler: same counting as Genel Bakış Bu Ay. Synthetic data only.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/report_period.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/order_ledger.dart';
import 'package:nohut_falafel_desktop/order_ledger_ui.dart';
import 'package:nohut_falafel_desktop/overview_metrics.dart';
import 'package:nohut_falafel_desktop/platform_net.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

final now = DateTime.utc(2026, 12, 21, 16);

Json line(int id, String name, double price, int qty) =>
    {'productId': id, 'name': name, 'price': price, 'qty': qty};

Json seeded() {
  final s = <String, dynamic>{...emptyPosState(),
    'settings': {'platformDeductionRates': {'Trendyol Go': 38.4, 'Yemeksepeti': 40.0, 'Migros Yemek': 30.0}},
    'localMenu': [{'id': 0, 'name': 'Falafel Dürüm', 'category': 'wrap', 'price': 160}],
  };
  final a = newLocalOrder(state: s, source: 'Masa', table: 2, productLines: [line(0, 'Falafel Dürüm', 160, 2)]);
  a['createdAt'] = '2026-12-20T10:00:00.000Z';
  recordPayment(a, orderDueCents(a), 'Kart');
  final b = newLocalOrder(state: s, source: 'Gel-Al', productLines: [line(0, 'Falafel Dürüm', 160, 1)],
    customer: {'name': 'Demo Müşteri'});
  b['createdAt'] = '2026-12-21T09:00:00.000Z';
  final c = newLocalOrder(state: s, source: 'Masa', table: 4, productLines: [line(0, 'Falafel Dürüm', 160, 1)]);
  c['createdAt'] = '2026-12-19T12:00:00.000Z';
  c['cancelled'] = true;
  s['trendyolGoOrders'] = [
    {'orderNumber': 'T1', 'status': 'Delivered', 'createdAt': '2026-12-18T15:00:00.000Z', 'totalCents': 50000,
      'lines': [{'name': 'Falafel Menü', 'qty': 2}]},
    {'orderNumber': 'T2', 'status': 'Cancelled', 'createdAt': '2026-12-18T16:00:00.000Z', 'totalCents': 20000},
  ];
  saveManualDailyPlatformSale(s, source: 'Yemeksepeti', day: '2026-12-20', grossCents: 95000,
    orderCount: 2, now: now, importedOrders: [
      {'id': 'YS1', 'time': '13:10', 'grossCents': 40000, 'netCents': null, 'status': 'delivered', 'note': ''},
      {'id': 'YS2', 'time': '19:45', 'grossCents': 55000, 'netCents': 33000, 'status': 'delivered', 'note': ''},
      {'id': 'YS3', 'time': '20:00', 'grossCents': 10000, 'netCents': null, 'status': 'cancelled', 'note': ''},
    ]);
  saveManualDailyPlatformSale(s, source: 'Migros Yemek', day: '2026-12-16', grossCents: 30000,
    orderCount: 1, now: now, importedOrders: [
      {'id': 'MG1', 'time': '18:20', 'grossCents': 30000, 'netCents': null, 'status': 'delivered', 'note': ''},
    ]);
  return s;
}

void main() {
  test('Bu Ay list counts the same orders as the Bu Ay card', () {
    final s = seeded();
    final rows = orderLedger(s, const ReportPeriod('2026-12-01', '2026-12-21'));
    final sum = LedgerSummary(rows);
    expect(sum.orders, monthToDateSales(s, '2026-12-21').orders);
    expect(sum.orders, 2 + 1 + 2 + 1);
    expect(sum.cancelled, 3);
    final ys2 = rows.singleWhere((r) => r.number == 'YS2');
    expect(ys2.netCents, 33000);
    expect(ys2.feePercent, 40);
    final ys1 = rows.singleWhere((r) => r.number == 'YS1');
    expect(ys1.feeCents, 16000);
    final t1 = rows.singleWhere((r) => r.number == 'T1');
    expect(t1.feeCents, (50000 * .384).round());
    final gelAl = rows.singleWhere((r) => r.channel == 'Gel-Al');
    expect(gelAl.status, 'Ödenmedi');
    expect(gelAl.note, 'Demo Müşteri');
    expect(rows.first.day.compareTo(rows.last.day) >= 0, isTrue);
  });

  testWidgets('paid local ledger row offers deletion by immutable ID; platform row does not', (t) async {
    t.view.physicalSize = const Size(1440, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final state = seeded();
    final paid = asMaps(state['orders']).singleWhere((o) => orderPaidCents(o) > 0);
    closeLocalTable(paid);
    expect(paid['closed'], true);
    int? selected;
    await t.pumpWidget(MaterialApp(theme: NohutBrand.theme(), home: Scaffold(
      body: SingleChildScrollView(child: OrderLedgerPage(state: state, now: now,
        onDeleteOrder: (id) => selected = id)))));
    await t.tap(find.byKey(const ValueKey('ledger-channel-Masa')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ledger-row-0')));
    await t.pumpAndSettle();
    expect(find.text('Ödendi'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('ledger-delete-order')));
    await t.pumpAndSettle();
    expect(selected, paid['id']);
    await t.tap(find.byKey(const ValueKey('ledger-channel-Yemeksepeti')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ledger-row-0')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('ledger-delete-order')), findsNothing);
  });

  testWidgets('page filters by channel and builds a PDF', (t) async {
    final render = Platform.environment['NOHUT_RENDER_DIR'];
    if (render != null) {
      await t.runAsync(() async {
        final body = FontLoader(NohutBrand.bodyFont)
          ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
          ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
        final heading = FontLoader(NohutBrand.headingFont)
          ..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
        final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await Future.wait([body.load(), heading.load(), icons.load()]);
      });
    }
    t.view.physicalSize = const Size(1440, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    List<int>? pdf;
    await t.pumpWidget(MaterialApp(theme: NohutBrand.theme(), home: Scaffold(
      backgroundColor: NohutBrand.cream,
      body: SingleChildScrollView(padding: const EdgeInsets.all(20),
        child: OrderLedgerPage(state: seeded(), now: now,
          savePdf: (bytes, name) async => pdf = bytes)))));
    expect(t.widget<Text>(find.byKey(const ValueKey('ledger-count'))).data, '6');
    if (render != null) {
      final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
      await t.runAsync(() async {
        final image = await layer.toImage(Offset.zero & t.view.physicalSize);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$render/ledger.png').writeAsBytes(bytes!.buffer.asUint8List());
      });
    }
    await t.tap(find.byKey(const ValueKey('ledger-channel-Yemeksepeti')));
    await t.pump();
    expect(t.widget<Text>(find.byKey(const ValueKey('ledger-count'))).data, '2');
    await t.tap(find.byKey(const ValueKey('ledger-row-0')));
    await t.pumpAndSettle();
    expect(find.text('Sipariş YS3'), findsOneWidget);
    await t.tap(find.text('Kapat'));
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('ledger-pdf')));
      for (var i = 0; i < 50 && pdf == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    });
    await t.pump();
    expect(pdf, isNotNull);
    expect(String.fromCharCodes(pdf!.take(4)), '%PDF');
    if (render != null) await t.runAsync(() => File('$render/ledger.pdf').writeAsBytes(pdf!));
    expect(t.takeException(), isNull);
  });
}
