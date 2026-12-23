import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/bulk_price.dart';
import 'package:nohut_falafel_desktop/daily_tasks.dart';
import 'package:nohut_falafel_desktop/market_price_line.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/product_links.dart';
import 'package:nohut_falafel_desktop/products_section.dart';
import 'package:nohut_falafel_desktop/sold_out_today.dart';
import 'package:nohut_falafel_desktop/stock.dart';

import '../products_stock_test.dart' show synthetic;

final now = DateTime.utc(2026, 12, 22, 15);

void main() {
  for (final (name, size) in [('genis', const Size(1240, 900)), ('dar', const Size(700, 1100))]) {
    testWidgets('products, stock, tasks, bulk price and price line at $name', (t) async {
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
        expect(t.takeException(), isNull, reason: what);
        if (dir == null) return;
        await t.runAsync(() async {
          final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$dir/urun-$what-$name.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
      var state = synthetic()..['employees'] = [{'id': 1, 'name': 'Test Personel', 'active': true}, {'id': 2, 'name': 'Deneme Kişi', 'active': true}];
      late BuildContext page;
      late StateSetter refresh;
      bool edit(void Function(Json) change) {
        final next = copyJson(state);
        try { change(next); } on FormatException { return false; }
        refresh(() => state = next);
        return true;
      }
      Future<void> show(Widget Function() child) async {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(debugShowCheckedModeBanner: false, theme: NohutBrand.theme(),
          home: Scaffold(body: StatefulBuilder(builder: (c, set) { page = c; refresh = set;
            return SingleChildScrollView(padding: const EdgeInsets.all(22), child: child()); })))));
        await t.pump();
      }
      Finder k(String v) => find.byKey(ValueKey(v));
      Future<void> tap(Finder f) async { await t.ensureVisible(f); await t.pumpAndSettle(); await t.tap(f); await t.pumpAndSettle(); }

      await show(() => ProductsSection(state: state, edit: edit, now: now));
      expect(find.text('1 online ürün bağlı değil'), findsOneWidget);
      await shot('cok');
      await tap(k('links-open'));
      await shot('eslestirme');
      final link = linkKey('Yemeksepeti', 'Falafel Dürüm + Ayran Menü');
      await tap(k('link-edit-$link'));
      await shot('bagla');
      await tap(k('link-pick-3'));
      await tap(k('link-pick-3'));
      await tap(k('link-save'));
      expect(ProductLink.parse((state['productLinks'] as Map)[link])!.parts, {1: 1, 2: 1});
      expect(find.text('Hepsi bağlı'), findsOneWidget);
      await tap(k('products-tab-Az Satan'));
      await shot('az');

      await tap(k('products-tab-Stok'));
      await tap(k('stock-add'));
      await t.enterText(k('stock-name'), 'Nohut');
      await t.enterText(k('stock-first'), 'çok');
      await tap(k('stock-save'));
      expect(find.textContaining('gibi yazın'), findsOneWidget);
      await t.enterText(k('stock-first'), '5 kg');
      await t.enterText(k('stock-warn'), '6 kg');
      await tap(k('stock-save'));
      expect(find.text('5 kg'), findsOneWidget);
      expect(find.text('1 malzeme azaldı'), findsOneWidget);
      await tap(k('stock-buy-1'));
      await t.enterText(k('stock-qty'), '3 kg');
      await tap(k('stock-move-save'));
      expect(find.text('8 kg'), findsOneWidget);
      edit((s) { addStockMove(s, item: saveStockItem(s, name: 'Lavaş', unit: 'adet', warnAt: 20), kind: 'count', qty: 12); });
      await t.pumpAndSettle();
      await shot('stok');
      await tap(k('products-tab-Tarifler'));
      await tap(k('recipe-row-1'));
      await t.enterText(k('recipe-1'), '80 g');
      await t.enterText(k('recipe-2'), '1');
      await shot('tarif');
      await tap(k('recipe-save'));
      expect(stockRecipes(state)[1], {1: 80, 2: 1});
      await shot('tarifler');

      await show(() => DailyTasksPanel(state: state, edit: edit, now: now));
      await tap(k('task-ideas-open'));
      await tap(k('task-add-close'));
      await t.enterText(k('task-text'), 'Çöpü at');
      await tap(find.text('Ekle'));
      final first = dailyTaskList(state, 'open').first['id'];
      await tap(k('task-$first'));
      expect(tasksDone(state, '2026-12-22'), isEmpty); // Nobody chosen yet.
      await tap(k('task-who-Test Personel'));
      await tap(k('task-$first'));
      expect(tasksDone(state, '2026-12-22')[first]!.staff, 'Test Personel');
      await t.pump(const Duration(seconds: 10));
      await t.pumpAndSettle();
      await shot('gorev');

      Map<Object, num>? prices;
      askBulkPrice(page, categories: const [('wrap', 'Dürümler'), ('drink', 'İçecekler')], products: [
        for (final p in asMaps(state['localMenu'])) (id: p['id'] as Object, name: '${p['name']}', category: '${p['category']}', price: p['price'] as num?)])
        .then((v) => prices = v);
      await t.pumpAndSettle();
      await t.enterText(k('bulk-value'), '10');
      await t.pumpAndSettle();
      await tap(k('bulk-row-3'));
      await shot('toplu-fiyat');
      await tap(k('bulk-save'));
      expect(prices, {1: 155, 2: 45, 4: 100});

      showSoldOutToday(page, products: asMaps(state['localMenu']), selected: soldOutToday(state),
        change: (id, out) => edit((s) => setSoldOutToday(s, id, out)));
      await t.pumpAndSettle();
      await tap(k('sold-out-2'));
      await shot('bugun-tukendi');
      expect(soldOutToday(state), {2});
      await tap(find.text('Tamam'));

      await show(() => SizedBox(width: 340, child: PriceLine(points: [
        for (final (i, c) in const [5990, 5990, 6490, 6490, 5790, 6990].indexed) (at: DateTime.utc(2026, 12, 1 + i * 4), cents: c)])));
      final mouse = await t.createGesture(kind: ui.PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getBottomLeft(find.byType(PriceLine)) + const Offset(150, -25));
      await t.pump();
      expect(find.textContaining('09.12.2026'), findsOneWidget);
      await shot('fiyat-cizgisi');
    });
  }
}
