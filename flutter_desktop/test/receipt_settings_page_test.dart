// Ayarlar › Yazıcı & Fiş (owner 2026-12-23): − and + on every measure, arrows
// that move the slip, and the slip itself beside them.
// PNGs only when NOHUT_RENDER_DIR is set.
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/receipt_preview.dart';
import 'package:nohut_falafel_desktop/receipt_settings.dart';

void main() {
  Finder key(String k) => find.byKey(ValueKey(k));
  late Json state;
  final boundary = GlobalKey();
  final out = Platform.environment['NOHUT_RENDER_DIR'];

  Future<void> open(WidgetTester t, {Size size = const Size(1290, 1500), Map<String, dynamic> settings = const {}}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    // Real letters: the test font is so wide that a short slip becomes a long one.
    await t.runAsync(() async {
      for (final (family, files) in [(NohutBrand.bodyFont, ['Barlow-Regular', 'Barlow-Bold']), (NohutBrand.headingFont, ['BreeSerif-Regular'])]) {
        final l = FontLoader(family);
        for (final f in files) { l.addFont(rootBundle.load('assets/brand/fonts/$f.ttf')); }
        await l.load();
      }
      await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });
    state = {'settings': {...settings}, 'orders': <Json>[]};
    await t.pumpWidget(RepaintBoundary(key: boundary, child: MaterialApp(debugShowCheckedModeBanner: false, theme: NohutBrand.theme(),
      home: Scaffold(body: StatefulBuilder(builder: (context, setState) => SingleChildScrollView(padding: const EdgeInsets.all(20),
        child: ReceiptSettings(state: state, edit: (change) {
          setState(() => change(state));
          return true;
        })))))));
    await t.pumpAndSettle();
  }

  /// The slip is drawn by the engine, outside the test clock.
  Future<void> drawn(WidgetTester t, [String? name]) async {
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(t.takeException(), isNull);
    if (out == null || name == null) return;
    await t.runAsync(() async {
      final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      final png = await image.toByteData(format: ImageByteFormat.png);
      File('$out/fis-$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> tap(WidgetTester t, String k) async {
    await t.ensureVisible(key(k));
    await t.tap(key(k));
    await t.pumpAndSettle();
  }
  Object? saved(String k) => (state['settings'] as Map)[k];
  bool on(WidgetTester t, String k) => t.widget<IconButton>(key(k)).onPressed != null;

  testWidgets('− and + save at once and stop at the limits', (t) async {
    await open(t);
    await tap(t, 'receiptLogoMm-plus');
    expect(saved('receiptLogoMm'), 19);
    await tap(t, 'receiptLogoMm-minus');
    await tap(t, 'receiptLogoMm-minus');
    expect(saved('receiptLogoMm'), 17);
    await tap(t, 'receiptSidePaddingMm-plus');
    expect(saved('receiptSidePaddingMm'), 3.5);
    expect(find.text('3,5 mm'), findsOneWidget);
    expect(on(t, 'printableWidthMm-plus'), isFalse, reason: '48 mm is the most this printer prints');
    // The paper can never get narrower than the print.
    for (var i = 0; i < 20 && on(t, 'paperWidthMm-minus'); i++) {
      await tap(t, 'paperWidthMm-minus');
    }
    expect(saved('paperWidthMm'), 48);
  });

  testWidgets('the arrows move the slip the way they point', (t) async {
    await open(t);
    expect(find.text('Yatayda ortada'), findsOneWidget);
    expect(on(t, 'receipt-centre'), isFalse);
    await tap(t, 'receipt-right');
    await tap(t, 'receipt-right');
    expect(saved('receiptOffsetMm'), 1);
    expect(find.text('1 mm sağda'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tap(t, 'receipt-left');
    }
    expect(find.text('0,5 mm solda'), findsOneWidget);
    await tap(t, 'receipt-down');
    expect(saved('receiptMarginMm'), 4.5);
    await tap(t, 'receipt-up');
    await tap(t, 'receipt-up');
    expect(saved('receiptMarginMm'), 3.5);
    await tap(t, 'receipt-centre');
    expect([saved('receiptOffsetMm'), saved('receiptMarginMm')], [0, 4]);
    // Never past the paper: 57 − 48 leaves 4,5 mm on each side.
    for (var i = 0; i < 30 && on(t, 'receipt-right'); i++) {
      await tap(t, 'receipt-right');
    }
    expect(saved('receiptOffsetMm'), 4.5);
  });

  testWidgets('the slip follows; long slip measures show the long slip', (t) async {
    await open(t);
    await drawn(t, 'kisa');
    double left() => t.getTopLeft(find.descendant(of: find.byType(ReceiptPaper), matching: find.byType(Image)).first).dx;
    final before = left();
    await tap(t, 'receipt-right');
    await tap(t, 'receipt-right');
    await drawn(t);
    expect(left(), closeTo(before + 5, .1), reason: '1 mm is 5 pixels');
    expect(key('receipt-lead'), findsNothing);
    await tap(t, 'receiptTopLeadMm-plus');
    expect(saved('receiptTopLeadMm'), 15);
    await drawn(t, 'uzun');
    expect(key('receipt-lead'), findsNWidgets(2), reason: 'every part of the long slip starts blank');
    expect(find.textContaining('1. parça'), findsOneWidget);
    expect(find.textContaining('2. parça'), findsOneWidget);
    await tap(t, 'receipt-split-long');
    await drawn(t);
    expect(find.textContaining('2. parça'), findsNothing);
  });

  testWidgets('beside each other also in the 1280 window', (t) async {
    await open(t, size: const Size(757, 1500));
    await drawn(t, 'orta');
    expect(t.getTopLeft(find.byType(ReceiptPaper)).dx, greaterThan(t.getTopLeft(key('receiptLogoMm-plus')).dx));
  });

  testWidgets('a number can be typed; ESC/POS cannot shift; defaults come back', (t) async {
    await open(t);
    await tap(t, 'receiptMaxPartMm-value');
    await t.enterText(find.byType(TextField).last, '5');
    await t.tap(find.text('Kaydet').last);
    await t.pumpAndSettle();
    expect(find.text('Parça uzunluğu 80–1000 mm olmalı'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, '150');
    await t.tap(find.text('Kaydet').last);
    await t.pumpAndSettle();
    expect(saved('receiptMaxPartMm'), 150);
    await open(t, settings: {'receiptTransport': 'escpos', 'receiptLogoMm': 22});
    expect(on(t, 'receipt-right') || on(t, 'receipt-left'), isFalse);
    await tap(t, 'receipt-defaults');
    await t.tap(find.widgetWithText(FilledButton, 'Onayla').last);
    await t.pumpAndSettle();
    expect(saved('receiptLogoMm'), 18);
    expect(saved('receiptTransport'), 'escpos');
  });

  testWidgets('the last order can be shown, and a narrow window fits', (t) async {
    await open(t, size: const Size(600, 1000));
    expect(key('receipt-sample-last'), findsNothing);
    (state['orders'] as List).add(<String, dynamic>{'id': 7, 'dailyNumber': 7, 'source': 'Gel-Al', 'createdAt': '2026-12-22T09:00:00Z',
      'batches': [{'id': 1, 'lines': [{'name': 'Humus', 'qty': 2, 'price': 120}]}], 'payments': <Json>[]});
    await tap(t, 'receiptLogoMm-plus');
    await tap(t, 'receipt-sample-last');
    await drawn(t, 'dar');
    expect(t.widget<ReceiptPaper>(find.byType(ReceiptPaper)).text, contains('Humus'));
  });
}
