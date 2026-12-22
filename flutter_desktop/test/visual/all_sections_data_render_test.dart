// Every Windows sidebar section with priced synthetic data, for the
// "read the logic, then redesign" pass over all 13 sections. PNGs only when
// NOHUT_RENDER_DIR is set; otherwise a smoke test that nothing throws.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/main.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

import 'pos_flow_render_test.dart' show shot;
import 'sections_data_render_test.dart' show seedPayroll, seedSections, settle;

const all = <(String, String)>[
  ('genel', 'Genel Bakış'), ('masalar', 'Masalar & Siparişler'), ('rezervasyon', 'Rezervasyonlar'),
  ('online', 'Online Siparişler'), ('platform', 'Platform Yönetimi'), ('geri-bildirim', 'Geri Bildirimler'),
  ('google', 'Google İşletme Profili'), ('qr-menu', 'QR Menü Yönetimi'), ('acik-hesap', 'Açık Hesaplar'),
  ('finans', 'Finans & Raporlar'), ('personel', 'Personel'), ('market', 'Market Fiyat Takibi'), ('ayarlar', 'Ayarlar'),
];

void main() {
  testWidgets('all 13 sections render with data at 1536', (t) async {
    if (Platform.environment['NOHUT_RENDER_DIR'] != null) {
      await t.runAsync(() async {
        final body = FontLoader(NohutBrand.bodyFont)
          ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
          ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
        final heading = FontLoader(NohutBrand.headingFont)
          ..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
        final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await Future.wait([body.load(), heading.load(), icons.load()]);
      });
    }
    final dir = Directory.systemTemp.createTempSync('nohut-all-sections');
    final file = '${dir.path}/db.sqlite3';
    final store = PosStore(databaseFile: file);
    final now = DateTime.now().toUtc();
    seedPayroll(store, now);
    seedSections(store, now);
    store.dispose();
    t.view.physicalSize = const Size(1536, 864);
    t.view.devicePixelRatio = 1;
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      t.view.reset();
      dir.deleteSync(recursive: true);
    });
    await t.pumpWidget(NohutFalafelApp(databaseFile: file, startServer: false));
    await t.pumpAndSettle();
    for (final (key, label) in all) {
      await t.ensureVisible(find.text(label).first);
      await t.tap(find.text(label).first);
      await settle(t);
      expect(t.takeException(), isNull, reason: label);
      await shot(t, 'all-$key');
    }
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(minutes: 2));
  });
}
