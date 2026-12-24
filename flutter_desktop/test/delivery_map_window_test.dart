// The map of an order we bring ourselves (owner 2026-12-24). Synthetic people.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/delivery_map_window.dart';
import 'package:nohut_falafel_desktop/live_orders_panel.dart' show showQuickOrder;
import 'package:nohut_falafel_desktop/trendyol_go_readonly.dart';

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

Map<String, dynamic> order({String type = 'STORE', Object? lat = '40.782', Object? lng = '30.381'}) => normalizeTgoPackage({
  'id': 'p1', 'orderNumber': '10000000001', 'packageStatus': 'Picking', 'deliveryType': type, 'packageCreationDate': DateTime.now().millisecondsSinceEpoch, 'totalPrice': 215.0,
  'customer': {'firstName': 'Örnek', 'lastName': 'Müşteri'}, 'customerNote': 'Zile basmayın',
  'address': {'phone': '0212 000 00 00', 'address1': 'Örnek Mah. 12. Cadde No: 3, J Blok, Daire 20', 'district': 'Serdivan', 'city': 'Sakarya', 'latitude': lat, 'longitude': lng},
  'lines': [{'name': 'Falafel Dürüm', 'price': 215.0, 'items': [{'isCancelled': false}]}]});

void main() {
  setUpAll(() => debugMapTile = (_) => CustomPaint(painter: _Streets()));
  tearDownAll(() => debugMapTile = null);

  test('the place of the customer comes with the order', () {
    expect((order()['customerLat'], order()['customerLng']), (40.782, 30.381));
    expect(order(lat: 0, lng: null).containsKey('customerLat'), isFalse);
  });

  testWidgets('from the order window to the map and the way', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var o = order();
    await t.pumpWidget(MaterialApp(theme: NohutBrand.theme(), home: RepaintBoundary(key: const ValueKey('shot'), child: Scaffold(body: Builder(builder: (c) =>
      TextButton(onPressed: () => showQuickOrder(c, o, DateTime.now()), child: const Text('Aç')))))));
    await t.tap(find.text('Aç'));
    await t.pumpAndSettle();
    await t.tap(find.text('Harita'));
    await t.pumpAndSettle();
    expect(find.text('2,6 km'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('map-line')), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(find.byKey(const ValueKey('map-x')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('quick-x')));
    await t.pumpAndSettle();
    // Trendyol's own courier brings it: no map.
    o = order(type: 'GO');
    await t.tap(find.text('Aç'));
    await t.pumpAndSettle();
    expect(find.text('Harita'), findsNothing);
  });

  testWidgets('window at the till, with and without a place', (t) async {
    final dir = Platform.environment['NOHUT_RENDER_DIR'];
    for (final (name, size, o) in [('till', const Size(1366, 768), order()), ('small', const Size(1024, 600), order()), ('no-place', const Size(1366, 768), order(lat: null))]) {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final uris = <Uri>[];
      await t.pumpWidget(RepaintBoundary(key: const ValueKey('shot'), child: MaterialApp(debugShowCheckedModeBanner: false, theme: NohutBrand.theme(),
        home: Scaffold(body: DeliveryMapWindow(order: o, open: (u) async => uris.add(u))))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('map-line')), name == 'no-place' ? findsNothing : findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('map-way')));
      await t.tap(find.byKey(const ValueKey('map-way')));
      expect(uris.single.queryParameters['destination'], name == 'no-place' ? contains('Serdivan') : '40.782,30.381');
      expect(t.takeException(), isNull);
      if (dir != null) {
        await t.runAsync(() async {
          final image = await t.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot'))).toImage();
          File('$dir/pos-map-$name.png').writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
        });
      }
    }
  });
}
