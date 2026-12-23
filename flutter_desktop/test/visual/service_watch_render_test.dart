import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/floor_plan.dart';
import 'package:nohut_falafel_desktop/internet_state.dart';
import 'package:nohut_falafel_desktop/ledger_ui.dart';
import 'package:nohut_falafel_desktop/pos_check.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/service_watch.dart';
import 'package:nohut_falafel_desktop/tables_panel.dart';

final now = DateTime.utc(2026, 12, 22, 15);
Json order(int id, String source, int minutes, {int? table, String service = 'Hazırlanıyor'}) => {
  'id': id, 'dailyNumber': id, 'source': source, 'table': table, 'serviceStatus': service, 'closed': false, 'cancelled': false,
  'createdAt': now.subtract(Duration(minutes: minutes)).toIso8601String(), 'payments': <Json>[],
  'batches': [{'id': 1, 'staff': 'Test Personel', 'lines': [
    {'name': 'Falafel Dürüm', 'price': 160, 'qty': 2}, {'name': 'Ayran', 'price': 35, 'qty': 1}]}],
};

void main() {
  for (final (name, size) in [('genis', const Size(1500, 1050)), ('dar', const Size(700, 1900))]) {
    testWidgets('waiting orders, table colours and the internet chip at $name', (t) async {
      final key = GlobalKey(), dir = Platform.environment['NOHUT_RENDER_DIR'];
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      if (dir != null) {
        await t.runAsync(() async {
          await (FontLoader(NohutBrand.bodyFont)..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
            ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'))).load();
          await (FontLoader(NohutBrand.headingFont)..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'))).load();
          await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
        });
      }
      Future<void> shot(String what) async {
        if (dir == null) return;
        await t.runAsync(() async {
          final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$dir/$what-$name.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
      final state = <String, dynamic>{...emptyPosState(), 'orders': [
        order(1, 'Masa', 105, table: 3, service: 'Teslim Edildi'), order(2, 'Masa', 70, table: 1, service: 'Teslim Edildi'),
        order(3, 'Masa', 12, table: 4), order(4, 'Gel-Al', 26)]};
      final net = InternetState(probe: () async => true)..online = false..changedAt = now;
      addTearDown(net.dispose);
      late BuildContext page;
      await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(debugShowCheckedModeBanner: false,
        theme: NohutBrand.theme(), home: Scaffold(body: Builder(builder: (c) { page = c; return SingleChildScrollView(child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(alignment: Alignment.centerRight, child: InternetChip(internet: net, onDetails: () {})),
            ServiceWatchBanner(items: ServiceWatch().visible(state, now), onOpen: (_) {}, onDelivered: (_) {}, onHide: (_) {}),
            Padding(padding: const EdgeInsets.all(22), child: MasalarBoard(state: state, now: now,
              positions: positionsFromJson(null), editing: false, onTable: (_) {}, onMove: (_, _) {}, onOpenOrder: (_) {},
              onPrintBill: (_) {}, onResetLayout: () {}, onCancelLayout: () {}, onSaveLayout: () {})),
            Padding(padding: const EdgeInsets.all(22), child: LedgerSheet(child: Material(type: MaterialType.transparency,
              child: ServiceWatchSettings(state: state, save: (_, _) {})))),
          ])); })))));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('1 sipariş gecikti'), findsOneWidget);
      await shot('bekleme');
      showPosCheck(page, [
        PosCheck('printer', 'Fiş yazıcısı', Icons.print_outlined, () async => (ok: true, text: 'XP-237B · test fişi gönderildi, kağıda bakın'), open: () {}),
        PosCheck('sound', 'Ses', Icons.volume_up_outlined, () async => (ok: true, text: 'Sipariş sesi çalındı')),
        PosCheck('internet', 'İnternet', Icons.language, () async => (ok: false, text: 'İnternet yok. Modemi ve kabloyu kontrol edin.'), open: () {}),
        PosCheck('trendyol', 'Trendyol Go', Icons.delivery_dining_outlined, () async => (ok: null, text: 'API bilgileri bekleniyor')),
      ]);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('1 konu ilgi istiyor'), findsOneWidget);
      await shot('her-seyi-dene');
    });
  }
}
