// Owner 2026-12-22: a campaign has a section per product, half portions, a
// discount on one product, and what is in a dish before and after ordering.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/home.dart';
import 'package:nohut_personel/models.dart';
import 'package:nohut_personel/order_payments.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/style.dart';

import '../walkthrough/synthetic_cloud.dart';
import 'render_harness.dart';

final _shot = GlobalKey();

Future<void> _capture(WidgetTester t, String name) => inEveryLanguage(t, (suffix) => _save(t, '$name$suffix'));

Future<void> _save(WidgetTester t, String name) async {
  final dir = Platform.environment['NOHUT_RENDER_DIR'];
  if (dir == null) return;
  await t.runAsync(() async {
    final image = await (_shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
    File('$dir/$name.png').writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(loadNohutFonts);
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<PersonelController> open(WidgetTester t) async {
    t.view.physicalSize = const Size(412, 1500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final cloud = SyntheticCloud(), link = cloud.link('personel')..pollEvery = Duration.zero;
    final c = PersonelController(NohutApi(), StaffNotifications());
    addTearDown(c.dispose);
    await t.runAsync(() async {
      await link.login('syn-personel', '47302');
      c.state = Map<String, dynamic>.from((await link.staffBootstrap())['state'] as Map);
    });
    c.online = true;
    await t.pumpWidget(RepaintBoundary(key: _shot, child: LangApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme,
      home: StaffHome(controller: c, onUnpair: () {}))));
    await t.pumpAndSettle();
    return c;
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('dish text on the tile and in full; each product of the campaign has its own options', (t) async {
    await open(t);
    await tap(t, find.text('Sipariş Al'));
    expect(find.textContaining('4 falafel, 2 ıspanaklı'), findsOneWidget);
    await _capture(t, 'tel-urun-icerik');
    await tap(t, find.byKey(const ValueKey('dish-3')));
    expect(find.textContaining('babagannuş, humus'), findsNWidgets(2));
    await t.tapAt(const Offset(200, 40));
    await t.pumpAndSettle();

    final tile = find.ancestor(of: find.text('Öğrenci Menüsü'), matching: find.byType(Card)).first;
    await tap(t, find.descendant(of: tile, matching: find.byTooltip('Sepete Ekle')));
    ScaffoldMessenger.of(t.element(find.byType(StaffHome))).clearSnackBars();
    await tap(t, find.byKey(const ValueKey('go-cart')));
    expect(find.text('› Falafel Dürüm'), findsOneWidget);
    await tap(t, find.text('Ürünleri düzenle'));
    for (final k in ['remove-1-Nane', 'spice-1-Acısız', 'cut-2-50']) {
      await tap(t, find.byKey(ValueKey(k)));
    }
    await t.enterText(find.byKey(const ValueKey('part-note-0-2')), 'soğuk');
    await t.pumpAndSettle();
    await _capture(t, 'tel-kampanya-bolumler');
    await tap(t, find.byKey(const ValueKey('edit-save')));
    expect(find.text('› Falafel Dürüm · Çıkar: Nane · Acısız'), findsOneWidget);
    expect(find.text('› Ayran · İndirim %50 · soğuk'), findsOneWidget);
    expect(find.text('1 × 160,00 ₺'), findsOneWidget);
    await _capture(t, 'tel-kampanya-sepet');
  });

  test('the order line keeps the menu price and sends every product', () {
    final e = CartEntry({'id': -100007, 'name': 'M', 'price': 180.0, 'components': [
      {'slot': 0, 'productId': 1, 'name': 'Falafel Dürüm', 'price': 140.0}, {'slot': 1, 'productId': 2, 'name': 'Ayran', 'price': 40.0}]});
    e.parts[1]['note'] = 'İndirim %50';
    e.note = 'İndirim %10';
    final l = e.asOrderLine();
    expect((l['expectedPriceCents'], l['adjustmentCents'], e.unitCents), (18000, -1800, 14200));
    expect((l['components'] as List).last, {'slot': 1, 'productId': 2, 'qty': 1, 'removed': <String>[], 'note': 'İndirim %50', 'adjustmentCents': -2000});
    final old = CartEntry({'id': -100007, 'name': 'M', 'price': 180.0, 'components': [{'name': 'Ayran', 'qty': 1}]});
    expect(old.asOrderLine().containsKey('components'), false, reason: 'an older Nohut POS sends no slots');
  });

  testWidgets('half a portion in the cart costs half', (t) async {
    await open(t);
    await tap(t, find.text('Sipariş Al'));
    final tile = find.ancestor(of: find.text('Falafel Dürüm'), matching: find.byType(Card)).first;
    await tap(t, find.descendant(of: tile, matching: find.byTooltip('Sepete Ekle')));
    ScaffoldMessenger.of(t.element(find.byType(StaffHome))).clearSnackBars();
    await tap(t, find.byKey(const ValueKey('go-cart')));
    await tap(t, find.text('Çıkar / Acı / Not'));
    await tap(t, find.byKey(const ValueKey('half')));
    await _capture(t, 'tel-yarim-porsiyon');
    await tap(t, find.byKey(const ValueKey('edit-save')));
    expect(find.text('1 × 70,00 ₺'), findsOneWidget);
    expect(find.text('Yarım porsiyon'), findsOneWidget);
  });

  testWidgets('the taken order shows what is in it, and a line can become half', (t) async {
    final c = await open(t);
    final order = c.orders.firstWhere((o) => o['table'] == 3);
    expect(billLines(order).last.parts, hasLength(2));
    await tap(t, find.text('Masalar').last);
    await tap(t, find.text('Masa 3').first);
    await tap(t, find.text('Siparişi Gör'));
    expect(find.text('› Falafel Dürüm · Çıkar: Nane · Acısız'), findsOneWidget);
    expect(find.textContaining('salatalık, nane, tarator'), findsWidgets);
    await _capture(t, 'tel-alinan-siparis');

    await tap(t, find.byKey(const ValueKey('discount-order')));
    await tap(t, find.text('Yalnız ürün'));
    await tap(t, find.byKey(const ValueKey('discount-line-l3')));
    await tap(t, find.text('%20'));
    await t.enterText(find.byKey(const ValueKey('discount-reason')), 'ikram');
    await t.pumpAndSettle();
    await _capture(t, 'tel-indirim-urun');
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Uygula')).onPressed, isNotNull);

    Json? edit;
    await t.pumpWidget(LangApp(home: Builder(builder: (ctx) => TextButton(child: const Text('aç'), onPressed: () async =>
      edit = await editBillLine(ctx, const BillLine(key: '1:0', name: 'Falafel Porsiyon', qty: 1, unit: 20000, allocated: 0, editable: true))))));
    await tap(t, find.text('aç'));
    await tap(t, find.byKey(const ValueKey('half')));
    await tap(t, find.byKey(const ValueKey('line-save')));
    expect(edit!['note'], 'Yarım porsiyon');
  });
}
