// Ekip: who works now, a day, the week; Personel see hours but no pay.
// Synthetic people only.

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/team_week.dart';
import 'package:nohut_personel/work_page.dart' show WorkFormat;

import 'visual/render_harness.dart';
import 'walkthrough/synthetic_cloud.dart';

Finder k(String key) => find.byKey(ValueKey(key));

Future<void> settle(WidgetTester t, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(loadNohutFonts);
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<(SyntheticCloud, CloudLink)> open(WidgetTester t, String role, Widget Function(CloudLink link) app, {double width = 390, bool dark = false}) async {
    t.view.physicalSize = Size(width, 1500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final cloud = SyntheticCloud();
    final link = cloud.link(role)..pollEvery = Duration.zero;
    await t.runAsync(() => link.login('syn-$role', '47302'));
    await t.pumpWidget(RepaintBoundary(key: shotKey, child: LangApp(key: UniqueKey(), theme: dark ? NohutStyle.darkTheme : NohutStyle.theme, home: app(link))));
    await settle(t);
    return (cloud, link);
  }

  testWidgets('Personel: now, the days by tap and swipe, a week and one person', (t) async {
    final (cloud, _) = await open(t, 'personel', (l) => TeamPage(link: l));
    final today = cloud.day(), monday = WorkFormat.mondayOf(today), next = WorkFormat.addDays(monday, 7);
    Finder says(String key, String text) => find.descendant(of: k(key), matching: find.text(text), matchRoot: true);
    expect(k('team-now-2'), findsOneWidget);
    expect(k('team-now-3'), findsNothing);
    expect(says('team-day-label', 'Bugün'), findsOneWidget);
    // No money anywhere for a colleague.
    expect(find.textContaining('₺'), findsNothing);
    expect(k('team-money-2'), findsNothing);
    await shot(t, 'team-personel');

    await t.fling(k('team-day-label'), const Offset(-200, 0), 800);
    await settle(t);
    expect(says('team-day-label', 'Yarın'), findsOneWidget);
    // The line of this moment belongs to today only.
    expect(k('team-now-line'), findsNothing);
    await t.fling(k('team-day-label'), const Offset(200, 0), 800);
    await settle(t);
    await t.tap(k('team-day-prev'));
    await settle(t);
    expect(says('team-day-label', 'Dün'), findsOneWidget);

    // Next Wednesday the second person is off.
    var shown = WorkFormat.addDays(today, -1);
    while (shown.compareTo(next) < 0) {
      await t.tap(k('team-day-next'));
      await settle(t, 2);
      shown = WorkFormat.addDays(shown, 1);
    }
    await settle(t);
    await t.tap(k('team-day-${WorkFormat.addDays(next, 2)}'));
    await settle(t);
    expect(k('team-off-2'), findsOneWidget);
    expect(k('team-day-person-3'), findsOneWidget);
    expect(find.text('Planı yok: Üçüncü Personel'), findsOneWidget);
    expect(says('team-day-person-3', 'Çalışıyor'), findsNothing);

    // Next week: also the plan that still waits for Nohut POS.
    await t.fling(k('team-plan-label'), const Offset(-200, 0), 800);
    await settle(t);
    expect(find.textContaining('Gelecek hafta'), findsOneWidget);
    expect(says('team-cell-3-${WorkFormat.addDays(next, 5)}', '12:00–20:00'), findsOneWidget);
    expect(says('team-hours-3', 'Plan 48 sa'), findsOneWidget);

    // Last week, one person: 5 x 8.5 hours against 40 planned.
    await t.tap(k('team-plan-prev'));
    await settle(t);
    await t.tap(k('team-plan-prev'));
    await settle(t);
    await t.tap(k('team-pick-3'));
    await settle(t);
    expect(find.textContaining('Geçen hafta'), findsOneWidget);
    expect(k('team-plan-person-3'), findsOneWidget);
    expect(says('team-hours-3', '42 sa 30 dk'), findsOneWidget);
    expect(says('team-hours-3', 'Plan 40 sa'), findsOneWidget);
    expect(find.text('Çalıştı 10:00–18:30'), findsNWidgets(5));
    await shot(t, 'team-one-person');
    await t.tap(k('team-pick-all'));
    await settle(t);
    expect(k('team-plan-person-3'), findsNothing);
  });

  testWidgets('Yönetici: the estimate, dark and small phone', (t) async {
    for (final (dark, width) in [(false, 390.0), (true, 320.0)]) {
      await open(t, 'yonetici', (l) => Scaffold(body: TeamScope(link: l, builder: (_, w) => ListView(padding: const EdgeInsets.all(12), children: [
        TeamDayCard(weeks: w, onOpen: () {}), const SizedBox(height: 18), TeamPlanCard(weeks: w, onOpenPayroll: () {})]))), width: width, dark: dark);
      expect(k('team-money-2'), findsOneWidget);
      expect(k('team-week-payroll'), findsOneWidget);
      await shot(t, 'team-yonetici-${dark ? 'dark' : 'light'}');
    }
  });

  test('a shift past midnight belongs to its first day; an open one counts until now', () {
    final p = TeamPerson({'id': 1, 'name': 'A', 'plans': [
      {'id': 'x', 'date': '2026-12-21', 'start': '18:00', 'end': '01:00', 'endsNextDay': true, 'dayOff': false, 'breakMinutes': 30}],
      'work': [{'start': '2026-12-21T15:00:00Z', 'end': '2026-12-21T22:00:00Z', 'breakMinutes': 30}, {'start': '2026-12-22T21:30:00Z', 'end': null}]});
    final now = DateTime.utc(2026, 12, 22, 22, 30);
    expect(p.plannedOn('2026-12-21'), 390);
    expect(p.workedOn('2026-12-21', now), 390);
    expect(p.workedOn('2026-12-22', now), 0);
    expect(p.workedOn('2026-12-23', now), 60);
    expect(p.openShift!.from, '00:30');
    expect(p.rateCents, isNull);
  });
}
