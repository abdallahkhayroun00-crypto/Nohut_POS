import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/event_popup.dart';

final boundary = GlobalKey();
var fontsLoaded = false;

Future<void> render(WidgetTester t, String name, PosEvent event) async {
  final dir = Platform.environment['NOHUT_RENDER_DIR'];
  t.view.physicalSize = const Size(1100, 760);
  t.view.devicePixelRatio = 1;
  addTearDown(() { t.view.resetPhysicalSize(); t.view.resetDevicePixelRatio(); });
  if (dir != null && !fontsLoaded) {
    fontsLoaded = true;
    await t.runAsync(() async {
      await Future.wait([
        (FontLoader(NohutBrand.bodyFont)
              ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
              ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'))
              ..addFont(rootBundle.load('assets/brand/fonts/Barlow-SemiBold.ttf')))
            .load(),
        (FontLoader(NohutBrand.headingFont)..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'))).load(),
        (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load(),
      ]);
    });
  }
  await t.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: NohutBrand.theme(),
    home: RepaintBoundary(
      key: boundary,
      child: Scaffold(
        backgroundColor: const Color(0xff7d8a80),
        body: Center(child: PosEventPopup(event: event, onOpen: () {}, onDismiss: () {})),
      ),
    ),
  ));
  await t.pump();
  if (dir == null) return;
  await t.runAsync(() async {
    final image = await (boundary.currentContext!.findRenderObject() as RenderRepaintBoundary).toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  testWidgets('event popups render', (t) async {
    await render(t, 'popup-rezervasyon', reservationEvent({
      'ref': 'F6A1C2D3', 'name': 'Selma Yılmaz', 'party': 4, 'status': 'awaitingConfirmation',
      'start': '2026-12-19T16:30:00Z', 'tables': [3], 'note': 'Doğum günü, pasta getireceğiz',
      'preorder': {'lines': [{'name': 'Beyrut Tabağı', 'qty': 2}, {'name': 'Humus', 'qty': 1}]},
    }));
    await render(t, 'popup-online', onlineOrderEvent({
      'orderNumber': '1042', 'customerName': 'Ali K.', 'pickup': false, 'totalCents': 54000,
      'customerNote': 'Zili çalmayın',
      'lines': [{'name': 'Falafel Dürüm', 'qty': 2, 'options': ['Acılı']}, {'name': 'Ayran', 'qty': 2}],
    }));
    await render(t, 'popup-yorum', reviewEvent([
      {'eventId': 'review:1', 'severity': 'normal', 'body': '5.0 ★ Falafeller çok taze, paket özenliydi'},
    ]));
    expect(find.byKey(const Key('event-popup-open')), findsOneWidget);
  });
}
