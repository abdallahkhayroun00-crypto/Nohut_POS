// Windows Rezervasyonlar in the current POS shell (owner 2026-12-18): list +
// detail, Misafir Geldi, Rezervasyona Bağla on an open bill and the third
// order type in + Masa Siparişi. Synthetic people only. Set NOHUT_RENDER_DIR
// to write PNGs; otherwise a smoke test that nothing throws.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/main.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

import 'pos_flow_render_test.dart' show click, line, onPlan, seed, shot;

Json withReservations() {
  final s = seed();
  // Every fixture (−10 … +190 min) must stay on today's Istanbul page, so
  // late in the evening / just after midnight the anchor moves inside the day.
  var now = DateTime.now().toUtc();
  final local = now.add(const Duration(hours: 3));
  final minute = local.hour * 60 + local.minute;
  if (minute + 191 > 1440) now = now.subtract(Duration(minutes: minute + 191 - 1440));
  if (minute < 11) now = now.add(Duration(minutes: 11 - minute));
  String at(int minutes) => now.add(Duration(minutes: minutes)).toIso8601String();
  Json r(String id, String ref, String status, int inMinutes, int party, List<int> tables, String name,
          {List<Json> pre = const [], String source = 'Website', String? note}) =>
      {
        'id': id,
        'ref': ref,
        'status': status,
        'start': at(inMinutes),
        'end': at(inMinutes + 90),
        'party': party,
        'tables': tables,
        'name': name,
        'phoneMasked': '+90 ••• ••• 0$party',
        if (status != 'cancelled') 'phone': '+90532000000$party',
        'contact': 'WhatsApp',
        'source': source,
        'note': ?note,
        if (pre.isNotEmpty) 'preorder': {'state': 'accepted', 'lines': pre},
      };
  s['reservations'] = [
    r('r1', 'NF-7K2Q', 'confirmed', 20, 4, [3], 'Örnek Misafir A.', note: 'Bebek sandalyesi', pre: [
      {'productId': 1, 'name': 'Falafel Tabağı', 'cents': 23000, 'qty': 2},
      {'productId': 2, 'name': 'Humus', 'cents': 11000, 'qty': 1},
      {'productId': 3, 'name': 'Ayran', 'cents': 3500, 'qty': 4},
    ]),
    r('r2', 'NF-3MA1', 'awaitingConfirmation', 50, 2, [2], 'Örnek Misafir B.'),
    r('r3', 'NF-Q2D9', 'confirmed', 100, 8, [3, 4], 'Örnek Doğum Günü', source: 'WhatsApp'),
    r('r4', 'NF-K7W3', 'cancelled', 70, 3, [5], 'Örnek Misafir D.'),
    r('r5', 'NF-8PZ4', 'confirmed', -10, 2, [4], 'Örnek Misafir C.', source: 'Telefon'),
  ];
  s['customers'] = [
    {'id': 41, 'name': 'Örnek Müşteri G.', 'phone': '0537 000 00 41', 'createdAt': at(-6000)},
  ];
  return s;
}

Future<void> mountReservations(WidgetTester t, Size size) async {
  final dir = Directory.systemTemp.createTempSync('nohut-res-'), file = '${dir.path}/db.sqlite3';
  final store = PosStore(databaseFile: file);
  store.replace(withReservations(), 0);
  store.dispose();
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(() async {
    await t.pumpWidget(const SizedBox.shrink());
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
    dir.deleteSync(recursive: true);
  });
  await t.pumpWidget(NohutFalafelApp(databaseFile: file, startServer: false));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Rezervasyonlar, Misafir Geldi, Rezervasyona Bağla and new type at 1536', (t) async {
    // Fonts load once through the shared flow harness when rendering.
    if (Platform.environment['NOHUT_RENDER_DIR'] != null) {
      await t.runAsync(() async {
        await Future.wait([
          (FontLoader('Segoe UI')
                ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
                ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf')))
              .load(),
          (FontLoader('Bree Serif')..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'))).load(),
          (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load(),
        ]);
      });
    }
    await mountReservations(t, const Size(1536, 864));
    await shot(t, 'res-1536-0-genel-bakis');
    await click(t, find.text('Rezervasyonlar').first);
    expect(t.takeException(), isNull);
    await shot(t, 'res-1536-1-liste');
    expect(find.text('Misafir Geldi'), findsWidgets);
    await click(t, find.text('Örnek Doğum Günü · 8 kişi'));
    await shot(t, 'res-1536-2-coklu-masa');
    await click(t, find.text('Örnek Misafir B. · 2 kişi'));
    expect(find.text('WhatsApp\'tan Onay İste'), findsOneWidget);
    await shot(t, 'res-1536-2b-whatsapp-onay');
    await click(t, find.text('Müşteri Onayladı'));
    await click(t, find.text('Evet, onayladı'));
    expect(find.text('Müşteri WhatsApp\'tan onayladı'), findsOneWidget);
    await click(t, find.text('Düzenle'));
    expect(find.textContaining('Rezervasyonu Düzenle'), findsOneWidget);
    await shot(t, 'res-1536-2c-duzenle');
    await click(t, find.text('Vazgeç').last);

    await click(t, find.text('Masalar & Siparişler').last);
    await shot(t, 'res-1536-3-masa-plani');
    await click(t, onPlan('Masa 3'));
    expect(find.text('Rezervasyona Bağla'), findsOneWidget);
    await click(t, find.text('Rezervasyona Bağla'));
    expect(find.text('Siparişi rezervasyona bağla'), findsOneWidget);
    await shot(t, 'res-1536-4-bagla-dialog');
    await click(t, find.text('Bağla ve ön siparişi ekle'));
    expect(t.takeException(), isNull);
    expect(find.textContaining('Rezervasyon NF-7K2Q'), findsWidgets);
    await shot(t, 'res-1536-5-baglandi');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();

    await click(t, find.text('Masa Siparişi').last);
    await click(t, find.text('Masa').last);
    await click(t, find.text('Rezervasyon').last);
    expect(find.text('Rezervasyon Bilgisi *'), findsOneWidget);
    await click(t, find.text('Rezervasyon Bilgisi *'));
    await t.enterText(find.byKey(const ValueKey('reservation-phone')), '0537');
    await t.pumpAndSettle();
    expect(find.text('Örnek Müşteri G.'), findsOneWidget);
    await shot(t, 'res-1536-6-numara-oneri');
    await click(t, find.text('Örnek Müşteri G.'));
    await t.enterText(find.widgetWithText(TextField, 'Saat (SS:DD) *'), '21:30');
    await click(t, find.text('Masa 5').last);
    await shot(t, 'res-1536-7-bilgi');
    expect(t.takeException(), isNull);
    expect(line(0, 'x', 1, 1)['qty'], 1);
  });
}
