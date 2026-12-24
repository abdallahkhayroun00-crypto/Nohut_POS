// Genel Bakış › Şu Anki Siparişler (owner 2026-12-24): who took the order on
// the card, and an online order opens in its own window.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/live_orders_panel.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';

void main() {
  final now = DateTime.utc(2026, 12, 24, 12);
  String ago(int m) => now.subtract(Duration(minutes: m)).toIso8601String();
  final online = <String, dynamic>{'source': 'Trendyol Go', 'orderNumber': '900112', 'status': 'Picking', 'totalCents': 60000, 'createdAt': ago(9),
    'customerName': 'Ayşe W', 'customerNote': 'Servis istiyorum', 'lines': [
      {'name': 'Duble Falafel Dürüm', 'qty': 2, 'unitPriceCents': 20000, 'options': <String>[], 'removed': ['Soğan'], 'extras': ['Humus']},
      {'name': 'Babagannuş', 'qty': 1, 'unitPriceCents': 20000}]};
  final masa = <String, dynamic>{'id': 1, 'source': 'Masa', 'table': 3, 'createdAt': ago(5), 'payments': <dynamic>[], 'batches': [
    {'id': 1, 'staff': 'Deniz', 'lines': [{'name': 'Falafel', 'qty': 1, 'price': 140}]},
    {'id': 2, 'staff': 'Ada', 'lines': [{'name': 'Ayran', 'qty': 1, 'price': 35}]}]};

  test('the one who opened the bill; online the customer; nothing when unknown', () {
    expect(orderPerson(masa), 'Deniz');
    expect(orderPerson(online), 'Ayşe W');
    expect(orderPerson({...online}..remove('customerName')), '');
    expect(orderPerson({'source': 'Gel-Al', 'batches': <dynamic>[]}), '');
  });

  testWidgets('name on the card, details in a window, one button to the page', (t) async {
    await t.runAsync(() async {
      for (final (f, files) in [(NohutBrand.bodyFont, ['Barlow-Regular', 'Barlow-Bold']), (NohutBrand.headingFont, ['BreeSerif-Regular'])]) {
        final l = FontLoader(f);
        for (final x in files) { l.addFont(rootBundle.load('assets/brand/fonts/$x.ttf')); }
        await l.load();
      }
    });
    t.view.physicalSize = const Size(900, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var went = 0;
    final did = <String>[];
    ValueChanged<Json> say(String w) => (o) => did.add('$w ${o['id']}');
    final key = GlobalKey();
    await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(debugShowCheckedModeBanner: false, theme: ThemeData(fontFamily: NohutBrand.bodyFont),
      home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: LiveOrdersPanel(orders: [masa, online], now: now,
        onOpen: say('open'), onAdd: say('add'), onPay: say('pay'), onCash: say('cash'), onDeliver: say('deliver'), onClose: say('close'), onOnline: () => went++, onAll: () {}))))));
    await t.pumpAndSettle();
    Future<void> save(String name) async {
      final dir = Platform.environment['NOHUT_RENDER_DIR'];
      if (dir == null) return;
      await t.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
        File('$dir/$name.png')..createSync(recursive: true)..writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      });
    }
    await save('pos-live-names');
    expect(find.text('Deniz'), findsOneWidget);
    expect(find.text('Ayşe W'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('live-order-900112')));
    await t.pumpAndSettle();
    await save('pos-online-order');
    expect(find.byKey(const ValueKey('quick-order')), findsOneWidget);
    expect(find.text('Çıkar: Soğan'), findsOneWidget);
    expect(find.text('Not: Servis istiyorum'), findsOneWidget);
    expect(went, 0);
    await t.tap(find.byKey(const ValueKey('quick-online')));
    await t.pumpAndSettle();
    expect(went, 1);
    expect(find.byKey(const ValueKey('quick-order')), findsNothing);
    // Masa: the same window, every button for that bill.
    for (final act in ['deliver', 'add', 'cash', 'pay', 'open']) {
      await t.tap(find.text('Masa 3'));
      await t.pumpAndSettle();
      if (act == 'deliver') await save('pos-quick-masa');
      expect(t.widget<Text>(find.byKey(const ValueKey('quick-person'))).data, 'Deniz');
      expect(t.widget<Text>(find.byKey(const ValueKey('quick-total'))).data, contains('175,00'));
      await t.tap(find.byKey(ValueKey('quick-$act')));
      await t.pumpAndSettle();
    }
    expect(did, ['deliver 1', 'add 1', 'cash 1', 'pay 1', 'open 1']);
    await t.tap(find.text('Masa 3'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('quick-x')));
    await t.pumpAndSettle();
    expect(did.length, 5);
    expect(t.takeException(), isNull);
  });
}
