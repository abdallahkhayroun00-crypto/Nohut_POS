import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/reservations_page.dart';
import 'package:nohut_personel/style.dart';
import 'visual/render_harness.dart';

void main() {
  setUpAll(loadNohutFonts);

  test('reject normalized impossible calendar dates and accept leap day', () {
    for (final day in ['2026-02-29', '2026-02-30', '2026-04-31', '2026-13-01', '2026-00-01', '2026-1-01']) {
      expect(ReservationsPage.validDay(day), isFalse, reason: day);
    }
    expect(ReservationsPage.validDay('2028-02-29'), isTrue);
    expect(ReservationsPage.validDay('2026-12-31'), isTrue);
  });

  for (final width in [320.0, 390.0, 768.0, 1280.0, 1920.0]) {
    for (final brightness in Brightness.values) {
      testWidgets('reservation date form ${width.toInt()} ${brightness.name}', (t) async {
        final c = PersonelController(NohutApi(), StaffNotifications())..online = true;
        addTearDown(c.dispose);
        final tomorrow = DateTime.now().toUtc().add(const Duration(days: 1)).toIso8601String();
        c.state = {'reservations': [
          {'id': 'bad', 'start': null},
          {'id': 'ok', 'ref': 'NF-TEST', 'status': 'confirmed', 'start': tomorrow,
            'party': 2, 'tables': [1], 'name': 'Örnek Misafir', 'source': 'Telefon'},
        ]};
        await renderScreen(t, 'reservations-${width.toInt()}-${brightness.name}',
          MaterialApp(theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
            themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            home: ReservationsPage(c: c, staffId: () => 1)),
          size: Size(width, 900), ratio: 1, brightness: brightness);
        expect(find.text('Örnek Misafir · 2 kişi'), findsOneWidget);
        expect(find.textContaining('1 rezervasyonun tarihi geçersiz'), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('new-reservation')));
        await t.pumpAndSettle();
        await t.enterText(find.widgetWithText(TextField, 'Telefon *'), '05000000000');
        await t.enterText(find.widgetWithText(TextField, 'Misafir adı *'), 'Örnek Test');
        await t.enterText(find.widgetWithText(TextField, 'Tarih (YYYY-AA-GG)'), '2026-02-30');
        await t.enterText(find.widgetWithText(TextField, 'Saat (SS:DD) *'), '20:30');
        await t.pumpAndSettle();
        expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Kaydet')).onPressed, isNull);
        await t.enterText(find.widgetWithText(TextField, 'Tarih (YYYY-AA-GG)'), '2028-02-29');
        await t.pumpAndSettle();
        expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Kaydet')).onPressed, isNotNull);
        expect(t.takeException(), isNull);
      });
    }
  }
}
