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
    expect(k('team-now-2'), findsOneWidget);
    expect(k('team-now-3'), findsNothing);
    expect(find.descendant(of: k('team-day-label'), matching: find.text('Bugün'), matchRoot: true), findsOneWidget);
    // No money anywhere for a colleague.
    expect(find.textContaining('₺'), findsNothing);
    expect(k('team-money-2'), findsNothing);
    await shot(t, 'team-personel');

    await t.fling(k('team-day-swipe'), const Offset(-200, 0), 800);
    await settle(t);
    expect(find.text('Yarın'), findsOneWidget);
    await t.fling(k('team-day-swipe'), const Offset(200, 0), 800);
    await settle(t);
    await t.fling(k('team-day-swipe'), const Offset(200, 0), 800);
    await settle(t);
    expect(find.text('Dün'), findsOneWidget);

    // Next Wednesday the second person is off.
    if (k('team-day-$today').evaluate().isEmpty) { await t.tap(k('team-day-next')); await settle(t); }
    await t.tap(k('team-day-next'));
    await settle(t);
    await t.tap(k('team-day-${WorkFormat.addDays(next, 2)}'));
    await settle(t);
    expect(k('team-off-2'), findsOneWidget);
    expect(find.text('Planı yok: Üçüncü Personel'), findsOneWidget);
    // Nobody is counted as working on a coming day.
    expect(find.descendant(of: k('team-day-person-3'), matching: find.text('Çalışıyor'), matchRoot: true), findsNothing);

    // Next week: also the plan that still waits for Nohut POS.
    await t.fling(k('team-plan-swipe'), const Offset(-200, 0), 800);
    await settle(t);
    expect(find.text('Gelecek hafta'), findsOneWidget);
    expect(find.descendant(of: k('team-cell-3-${WorkFormat.addDays(next, 5)}'), matching: find.text('12:00'), matchRoot: true), findsOneWidget);
    expect(find.descendant(of: k('team-hours-3'), matching: find.text('Çalışılan 0 sa · Plan 48 sa'), matchRoot: true), findsOneWidget);

    // Last week, one person: 5 x 8.5 hours against 40 planned.
    await t.tap(k('team-plan-prev'));
    await settle(t);
    await t.tap(k('team-plan-prev'));
    await settle(t);
    await t.tap(k('team-pick-3'));
    await settle(t);
    expect(find.text('Geçen hafta'), findsOneWidget);
    expect(k('team-plan-person-2'), findsNothing);
    expect(find.descendant(of: k('team-hours-3'), matching: find.text('Çalışılan 42 sa 30 dk · Plan 40 sa'), matchRoot: true), findsOneWidget);
    expect(find.text('Çalıştı 10:00–18:30'), findsNWidgets(5));
    await shot(t, 'team-one-person');
  });

  testWidgets('Yönetici: the estimate, dark and small phone', (t) async {
    for (final (dark, width) in [(false, 390.0), (true, 340.0)]) {
      await open(t, 'yonetici', (l) => Scaffold(body: TeamScope(link: l, builder: (_, w) => ListView(padding: const EdgeInsets.all(12), children: [
        TeamDayCard(weeks: w), const SizedBox(height: 12), TeamPlanCard(weeks: w, onOpenPayroll: () {})]))), width: width, dark: dark);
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
