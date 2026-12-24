// The map of an order we bring ourselves (owner 2026-12-24). Synthetic people.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/delivery_map_window.dart';
import 'package:nohut_personel/order_sheet.dart';
import 'package:nohut_personel/style.dart';

import 'visual/render_harness.dart';

/// Streets of nowhere: no network in a test.
class _Streets extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final road = Paint()..color = Colors.white..strokeWidth = s.width / 18, block = Paint()..color = const Color(0xffDEDACE);
    c.drawRect(Offset.zero & s, Paint()..color = const Color(0xffEDEBE3));
    for (final f in [.15, .6]) { c.drawRect(Rect.fromLTWH(s.width * f, s.height * .2, s.width * .2, s.height * .22), block); }
    c.drawRect(Rect.fromLTWH(s.width * .1, s.height * .62, s.width * .3, s.height * .2), Paint()..color = const Color(0xffCFE3C8));
    c.drawLine(Offset(s.width * .5, 0), Offset(s.width * .5, s.height), road);
    c.drawLine(Offset(0, s.height * .5), Offset(s.width, s.height * .5), road);
  }
  @override
  bool shouldRepaint(_) => false;
}

void main() {
  setUpAll(() async {
    await loadNohutFonts();
    debugMapTile = (_) => CustomPaint(painter: _Streets());
  });
  tearDownAll(() => debugMapTile = null);

  Map<String, dynamic> order([Map<String, dynamic> more = const {}]) => {
    'source': 'Trendyol Go', 'packageId': 'p1', 'orderNumber': '10000000001', 'status': 'Picking', 'totalCents': 21500, 'createdAt': DateTime.now().toUtc().toIso8601String(),
    'customerName': 'Örnek Müşteri', 'customerNote': 'Zile basmayın', 'customerPhone': '0212 000 00 00', 'lines': [{'name': 'Ayran', 'qty': 1, 'unitPriceCents': 4000}],
    'deliveryAddress': 'Örnek Mah. 12. Cadde No: 3, J Blok, Daire 20 · Serdivan · Sakarya', 'customerLat': 40.782, 'customerLng': 30.381, ...more};
  Widget app(Widget Function(BuildContext) child, {ThemeMode mode = ThemeMode.light}) => LangApp(theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme, themeMode: mode,
    home: Scaffold(body: Builder(builder: child)));

  for (final (name, size, dark) in [('phone', const Size(390, 780), false), ('small-dark', const Size(320, 568), true), ('tablet', const Size(1100, 760), false)]) {
    testWidgets('map window $name', (t) async {
      final opened = <Uri>[];
      await renderScreen(t, 'delivery-map-$name', app((_) => DeliveryMapWindow(order: order(), open: (u) async => opened.add(u)), mode: dark ? ThemeMode.dark : ThemeMode.light),
        size: size, brightness: dark ? Brightness.dark : Brightness.light);
      expect(find.textContaining('2,6 km'), findsWidgets);
      expect(find.byKey(const ValueKey('map-line')), findsOneWidget);
      for (final key in ['map-way', 'map-call']) {
        await t.ensureVisible(find.byKey(ValueKey(key)));
        await t.tap(find.byKey(ValueKey(key)));
      }
      expect(opened.first.queryParameters['destination'], '40.782,30.381');
      expect('${opened.last}', 'tel:02120000000');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('no place from the platform: the address and the way to it, no line', (t) async {
    await renderScreen(t, 'delivery-map-no-place', app((_) => DeliveryMapWindow(order: order({'customerLat': null, 'customerLng': null}))), size: const Size(390, 700));
    expect(find.byKey(const ValueKey('map-no-place')), findsOneWidget);
    expect(find.byKey(const ValueKey('map-line')), findsNothing);
    expect(find.byKey(const ValueKey('map-distance')), findsNothing);
  });

  testWidgets('the order window has the button for our own open deliveries only', (t) async {
    var o = order();
    await t.pumpWidget(app((c) => TextButton(onPressed: () => showPlatformOrder(c, o, cloud: true), child: const Text('Aç'))));
    Future<void> open() async { await t.tap(find.byType(TextButton).first); await t.pumpAndSettle(); }
    await open();
    await t.tap(find.byKey(const ValueKey('quick-map')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('delivery-map')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('map-x')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('quick-x')));
    await t.pumpAndSettle();
    for (final more in [{'status': 'Delivered'}, {'pickup': true}, {'deliveryAddress': null, 'customerLat': null}]) {
      o = order(more);
      await open();
      expect(find.byKey(const ValueKey('quick-map')), findsNothing, reason: '$more');
      await t.tap(find.byKey(const ValueKey('quick-x')));
      await t.pumpAndSettle();
    }
  });
}
