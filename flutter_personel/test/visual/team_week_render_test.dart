// Yönetici "Vardiya & Mesai" week card from the cloud overview's team.week.
// Synthetic people and hours only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/cloud_team_week.dart';
import 'package:nohut_personel/style.dart';

import 'render_harness.dart';

Map<String, dynamic> dayRow({List<Map<String, dynamic>> plans = const [], List<Map<String, dynamic>> shifts = const []}) =>
    {'plans': plans, 'shifts': shifts};

Map<String, dynamic> week(String start, List<Map<String, dynamic>> people) =>
    {'team': {'week': {'start': start, 'end': '2026-12-27', 'people': people}}};

final current = week('2026-12-21', [
  {
    'id': 'a', 'name': 'Test Personel A', 'payType': 'Saatlik', 'rateCents': 10000,
    'plannedMinutes': 600, 'workedMinutes': 420, 'earnedCents': 70000, 'open': true,
    'days': {
      '2026-12-21': dayRow(plans: [{'start': '11:00', 'end': '16:00'}],
          shifts: [{'start': '11:05', 'end': '16:02', 'minutes': 297}]),
      '2026-12-22': dayRow(plans: [{'start': '11:00', 'end': '16:00'}],
          shifts: [{'start': '11:30', 'end': null, 'open': true, 'minutes': 123}]),
      for (final d in ['23', '24', '25', '26', '27']) '2026-12-$d': dayRow(),
    },
  },
  {
    'id': 'b', 'name': 'Test Personel B', 'payType': null, 'rateCents': null,
    'plannedMinutes': 420, 'workedMinutes': 0, 'earnedCents': null, 'open': false,
    'days': {
      '2026-12-21': dayRow(),
      '2026-12-22': dayRow(plans: [{'start': '18:00', 'end': '01:00', 'endsNextDay': true}]),
      for (final d in ['23', '24', '25', '26', '27']) '2026-12-$d': dayRow(),
    },
  },
]);

void main() {
  setUpAll(loadNohutFonts);
  for (final mode in [Brightness.light, Brightness.dark]) {
    testWidgets('team week card ${mode.name}', (t) async {
      await renderScreen(t, 'cloud-team-week-${mode.name}', MaterialApp(
        debugShowCheckedModeBanner: false, theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
        home: Scaffold(body: ListView(padding: const EdgeInsets.all(12), children: [
          TeamWeekCard(overview: current, day: '2026-12-22', onOpenPayroll: () {},
              loadDay: (d) async => week('2026-12-14', [])),
        ])),
      ), size: const Size(412, 1100), brightness: mode);
      expect(t.takeException(), isNull);
      expect(find.text('7 sa'), findsWidgets);
      expect(find.byKey(const ValueKey('team-week-money-b')), findsOneWidget);
      expect(find.text('Ücret belirlenmedi'), findsOneWidget);
      expect(find.textContaining('11:30–şimdi'), findsOneWidget);
      expect(find.text('Çalışıyor'), findsOneWidget);
    });
  }

  testWidgets('previous week loads through loadDay', (t) async {
    final asked = <String>[];
    await t.pumpWidget(MaterialApp(theme: NohutStyle.theme, home: Scaffold(body: ListView(children: [
      TeamWeekCard(overview: current, day: '2026-12-22', loadDay: (d) async {
        asked.add(d);
        return week('2026-12-14', []);
      }),
    ]))));
    await t.tap(find.byKey(const ValueKey('team-week-prev')));
    await t.pumpAndSettle();
    expect(asked, ['2026-12-15']);
    expect(find.text('Bu hafta plan veya Mesai kaydı yok.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('team-week-next')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('team-week-person-a')), findsOneWidget);
  });
}
