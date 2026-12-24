import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/main.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/order_reporting.dart';

void main() {
  testWidgets(
    'fifteen branded destinations include reservations, finance, staff, products, QR management, platforms, orders and reviews',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('nohut-brand-');
      final file = '${dir.path}/db';
      final db = PosStore(databaseFile: file);
      final state = emptyPosState();
      state['settings'] = {'qrAutoSync': false, 'autoPrint': false};
      final today = DateTime.now().toUtc();
      final yesterday = today.subtract(const Duration(days: 1));
      state['trendyolGoOrders'] = [
        {
          'source': 'Trendyol Go',
          'orderNumber': 'PLATFORM-99',
          'createdAt': today.toIso8601String(),
          'status': 'Delivered',
          'paymentType': 'PAY_WITH_CARD',
          'totalCents': 80000,
          'lines': [
            {'qty': 2, 'name': 'Vegan Özel Tabağı'},
          ],
        },
        {
          'source': 'Trendyol Go',
          'orderNumber': 'PLATFORM-98',
          'createdAt': yesterday.toIso8601String(),
          'status': 'Delivered',
          'totalCents': 4500,
          'lines': [
            {'qty': 1, 'name': 'Çay'},
          ],
        },
      ];
      db.replace(state, db.read().revision);
      db.dispose();
      t.view.physicalSize = const Size(1440, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(() async {
        await t.pumpWidget(const SizedBox.shrink());
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
        dir.deleteSync(recursive: true);
      });
      await t.runAsync(() async {
        final body = FontLoader(NohutBrand.bodyFont)
          ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
          ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
        final heading = FontLoader(
          NohutBrand.headingFont,
        )..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await Future.wait([body.load(), heading.load(), icons.load()]);
      });
      await t.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('brand-capture'),
          child: NohutFalafelApp(databaseFile: file, startServer: false),
        ),
      );
      await t.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is ListTile &&
              w.key is ValueKey<String> &&
              (w.key as ValueKey<String>).value.startsWith('navigation-'),
        ),
        findsNWidgets(15),
      );
      expect(find.byKey(const ValueKey('navigation-reservations')), findsOneWidget);
      expect(find.byKey(const ValueKey('navigation-all-orders')), findsOneWidget);
      expect(find.byKey(const ValueKey('navigation-market-prices')), findsOneWidget);
      expect(find.byKey(const ValueKey('navigation-finance')), findsOneWidget);
      expect(find.byKey(const ValueKey('navigation-platform')), findsOneWidget);
      expect(find.text('Personel Yönetimi'), findsNothing);
      expect(find.byKey(const ValueKey('navigation-online')), findsOneWidget);
      expect(find.byKey(const ValueKey('navigation-payments')), findsNothing);
      await t.runAsync(
        () => precacheImage(
          const AssetImage('assets/brand/nohut-logo.webp'),
          t.element(find.byType(NohutFalafelApp)),
        ),
      );
      await t.pumpAndSettle();
      final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('brand-capture')),
      );
      await t.runAsync(() async {
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final proof = File('build/desktop-brand-proof.png');
        proof.parent.createSync(recursive: true);
        proof.writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await t.tap(find.byKey(const ValueKey('navigation-finance')));
      await t.pumpAndSettle();
      // Raporlar lives here now; wages moved to the Personel section.
      expect(find.byKey(const ValueKey('finance-tab-Satış Raporu')), findsOneWidget);
      expect(find.byKey(const ValueKey('finance-tab-Günlük Malzeme')), findsOneWidget);
      expect(find.byKey(const ValueKey('finance-tab-Haftalık Maaşlar')), findsNothing);
      expect(find.byKey(const ValueKey('navigation-reports')), findsNothing);
      expect(t.takeException(), isNull);
      await t.tap(find.byKey(const ValueKey('navigation-staff')));
      await t.pumpAndSettle();
      for (final tab in ['Haftalık Çizelge', 'Maaşlar', 'Hesaplar & Yetkiler', 'Telefon Bağlantısı', 'Ekip']) {
        await t.tap(find.text(tab).first);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: tab);
      }
      await t.tap(find.byKey(const ValueKey('navigation-online')));
      await t.pumpAndSettle();
      expect(
        find.widgetWithText(FilterChip, 'Trendyol Go'),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilterChip, 'Yemeksepeti'), findsOneWidget);
      expect(find.text('Değerlendirmeleri Getir'), findsNothing);
      expect(find.textContaining('Tamamlanan ve iptal edilenler'), findsOneWidget);
      await t.ensureVisible(find.textContaining('Tamamlanan ve iptal edilenler'));
      await t.tap(find.textContaining('Tamamlanan ve iptal edilenler'));
      await t.pumpAndSettle();
      expect(find.text('Teslim Edildi'), findsOneWidget);
      expect(find.text(istanbulStamp(today.toIso8601String())), findsOneWidget);
      expect(find.textContaining('Platform no: PLATFORM-98'), findsNothing);
      await t.tap(find.text('Geçmiş'));
      await t.pumpAndSettle();
      expect(find.textContaining('Platform no: PLATFORM-98'), findsOneWidget);
      expect(find.textContaining('Platform no: PLATFORM-99'), findsNothing);
      await t.enterText(
        find.byType(TextField).first,
        'no-match',
      );
      await t.pumpAndSettle();
      expect(find.textContaining('Platform no: PLATFORM-98'), findsNothing);
      await t.enterText(
        find.byType(TextField).first,
        'PLATFORM-98',
      );
      await t.pumpAndSettle();
      expect(find.textContaining('Platform no: PLATFORM-98'), findsOneWidget);
      await t.ensureVisible(find.widgetWithText(FilterChip, 'Bugün'));
      await t.tap(find.widgetWithText(FilterChip, 'Bugün'));
      await t.pumpAndSettle();
      expect(find.textContaining('Tamamlanan ve iptal edilenler'), findsOneWidget);
      await t.ensureVisible(find.textContaining('Tamamlanan ve iptal edilenler'));
      await t.tap(find.textContaining('Tamamlanan ve iptal edilenler'));
      await t.pumpAndSettle();
      expect(find.textContaining('Platform no: PLATFORM-99'), findsOneWidget);
      expect(find.textContaining('Platform no: PLATFORM-98'), findsNothing);
      expect(find.text('PAY_WITH_CARD'), findsNothing);
      await t.ensureVisible(find.widgetWithText(FilterChip, 'Migros Yemek'));
      await t.tap(find.widgetWithText(FilterChip, 'Migros Yemek'));
      await t.pumpAndSettle();
      expect(find.text('Migros Yemek · Bağlı değil'), findsOneWidget);
      expect(find.byTooltip('Migros Yemek panelini aç'), findsOneWidget);
      expect(find.textContaining('Platform no: PLATFORM-99'), findsNothing);
      await t.tap(find.byKey(const ValueKey('navigation-reviews')));
      await t.pumpAndSettle();
      // Spec §23.6: reviews come from the background sync; no manual Store ID.
      expect(find.textContaining('Entegrasyon durumu'), findsOneWidget);
      expect(find.text('Şube ID (Store ID)'), findsNothing);
      await t.tap(find.text('Google Maps'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('feedback-open-google')));
      await t.pumpAndSettle();
      expect(find.text('Google Hesabını Bağla'), findsOneWidget);
      expect(find.byKey(const ValueKey('google-tab-Performans')), findsOneWidget);
      expect(find.byKey(const ValueKey('google-tab-İzinler')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('navigation-reviews')));
      await t.pumpAndSettle();
      await t.tap(find.text('Google Maps'));
      await t.pumpAndSettle();
      await t.tap(find.text('Partner Paneli'));
      await t.pumpAndSettle();
      expect(find.text('Partner Panelini Aç'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('navigation-settings')));
      await t.pumpAndSettle();
      expect(find.text('Telefon Bağlantısı'), findsNothing);
      for (final tab in ['Entegrasyonlar', 'Yazıcı & Fiş']) {
        await t.tap(find.text(tab).first);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
      expect(find.byKey(const ValueKey('receipt-transport-windows')), findsOneWidget);
      expect(find.byKey(const ValueKey('printer-test')), findsOneWidget);
    },
  );
}
