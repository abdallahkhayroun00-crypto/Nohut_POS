import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/pos_notices.dart';

void main() {
  testWidgets('cards: every detail, wait behind a window, close by themselves', (t) async {
    final dir = Platform.environment['NOHUT_RENDER_DIR'];
    t.view.physicalSize = const Size(1100, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    if (dir != null) {
      await t.runAsync(() async {
        final body = FontLoader(NohutBrand.bodyFont);
        for (final w in ['Regular', 'SemiBold', 'Bold']) { body.addFont(rootBundle.load('assets/brand/fonts/Barlow-$w.ttf')); }
        await body.load();
        await (FontLoader(NohutBrand.headingFont)..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'))).load();
        await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      });
    }
    var free = true;
    final opened = <String>[];
    final notices = PosNotices(free: () => free);
    final boundary = GlobalKey();
    await t.pumpWidget(RepaintBoundary(key: boundary, child: MaterialApp(debugShowCheckedModeBanner: false,
      theme: NohutBrand.theme(), home: Scaffold(backgroundColor: NohutBrand.cream,
        floatingActionButton: PosNoticeStack(notices: notices, onOpen: opened.add)))));
    notices.add(const PosNotice(id: 'late', title: 'Trendyol Go 1042 gecikti', body: '31 dk bekliyor', open: 'order.platform', urgent: true));
    notices.add(const PosNotice(id: 'stock', title: '2 malzeme azaldı', body: 'Lavaş: 12 adet kaldı\nNohut: 2 kg kaldı', open: 'stock'));
    notices.add(const PosNotice(id: 'print', title: 'Yazdırma kontrol gerekli · Sipariş 214',
      body: 'Yazıcıyı kontrol edin; fişi gerekirse elle yeniden yazdırın.', open: 'print.error', urgent: true));
    notices.add(const PosNotice(id: 'report', title: 'Gün sonu raporu hazır', body: 'Net: 8.420,00 ₺', open: 'report.daily'));
    await t.pump();
    expect(find.byType(PosNoticeCard), findsNWidgets(3));
    expect(find.textContaining('+1 bildirim daha'), findsOneWidget);
    if (dir != null) {
      await t.runAsync(() async {
        final image = await (boundary.currentContext!.findRenderObject() as RenderRepaintBoundary).toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$dir/bildirim-kartlari.png').writeAsBytes(bytes!.buffer.asUint8List());
      });
    }
    free = false;
    await t.pump(const Duration(seconds: 40));
    expect(notices.items.length, 4, reason: 'waits while a window is open');
    free = true;
    for (var i = 0; i < 40; i++) { await t.pump(const Duration(seconds: 1)); }
    expect(notices.items.map((n) => n.id), ['print', 'late'], reason: 'urgent ones stay');
    await t.tap(find.text('Yazdırma kontrol gerekli · Sipariş 214'));
    await t.pump();
    expect(opened, ['print.error']);
    await t.tap(find.byKey(const ValueKey('notice-close-late')));
    await t.pump();
    expect(notices.items, isEmpty);
    notices.dispose();
  });
}
