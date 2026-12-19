// Online Siparişler → Migros Yemek / Yemeksepeti with orders imported from a
// synthetic partner-panel CSV, and the import dialog. Synthetic data only.
// PNGs only when NOHUT_RENDER_DIR is set.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/main.dart';
import 'package:nohut_falafel_desktop/platform_statement.dart';
import 'package:nohut_falafel_desktop/platform_statement_ui.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

import 'pos_flow_render_test.dart' show shot;

String _istDay(DateTime d) =>
    d.toUtc().add(const Duration(hours: 3)).toIso8601String().substring(0, 10);
String _tr(String iso) => '${iso.substring(8, 10)}.${iso.substring(5, 7)}.${iso.substring(0, 4)}';

String migrosCsv(DateTime now) {
  final rows = ['Sipariş No;Sipariş Tarihi;Sipariş Durumu;Toplam Tutar;Hakediş;Ürünler'];
  const items = ['2 Falafel Dürüm, 1 Ayran', '1 Falafel Tabağı, 1 Humus',
    '3 Falafel Dürüm', '1 Falafel Tabağı, 2 Ayran'];
  var n = 1;
  for (var back = 1; back <= 3; back++) {
    final day = _tr(_istDay(now.subtract(Duration(days: back))));
    for (var i = 0; i < 4; i++) {
      final gross = 32000 + i * 7350 + back * 1200;
      final cancelled = back == 2 && i == 3;
      rows.add('MG${(48210 + n++).toString()};$day ${12 + i * 2}:${(i * 13) % 60 < 10 ? '0' : ''}${(i * 13) % 60};'
          '${cancelled ? 'İptal Edildi' : 'Teslim Edildi'};${(gross / 100).toStringAsFixed(2).replaceAll('.', ',')};'
          '${cancelled ? '' : ((gross * 0.74).round() / 100).toStringAsFixed(2).replaceAll('.', ',')};${items[i]}');
    }
  }
  return rows.join('\r\n');
}

Future<void> _fonts(WidgetTester t) => t.runAsync(() async {
  final body = FontLoader(NohutBrand.bodyFont)
    ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
    ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
  final heading = FontLoader(NohutBrand.headingFont)
    ..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
  final icons = FontLoader('MaterialIcons')
    ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await Future.wait([body.load(), heading.load(), icons.load()]);
});

void main() {
  testWidgets('Online Siparişler with imported Migros report', (t) async {
    final now = DateTime.now();
    final s = <String, dynamic>{
      ...emptyPosState(),
      'settings': {'autoPrint': false, 'qrAutoSync': false},
    };
    final p = PlatformStatement.parse(migrosCsv(now), source: 'Migros Yemek', now: now);
    p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
    final dir = Directory.systemTemp.createTempSync('nohut-stmt-'),
        file = '${dir.path}/db.sqlite3';
    final store = PosStore(databaseFile: file);
    store.replace(s, 0);
    store.dispose();
    t.view.physicalSize = const Size(1536, 864);
    t.view.devicePixelRatio = 1;
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
      dir.deleteSync(recursive: true);
    });
    if (Platform.environment['NOHUT_RENDER_DIR'] != null) await _fonts(t);
    await t.pumpWidget(NohutFalafelApp(databaseFile: file, startServer: false));
    await t.pumpAndSettle();
    await t.tap(find.text('Online Siparişler').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Migros Yemek').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Geçmiş').first);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('statement-archive-Migros Yemek')), findsOneWidget);
    expect(t.takeException(), isNull);
    await shot(t, 'csv-1-migros-arsiv');

    await t.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false, theme: NohutBrand.theme(), home: Scaffold(
      backgroundColor: NohutBrand.cream,
      body: PlatformStatementImportDialog(source: 'Migros Yemek',
        state: <String, dynamic>{...emptyPosState()},
        pickFile: () async => migrosCsv(now), onEdit: (_) => true))));
    await t.tap(find.byKey(const ValueKey('statement-pick')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('statement-complete')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await shot(t, 'csv-2-aktar-penceresi');
  });
}
