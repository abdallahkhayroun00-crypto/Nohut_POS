// Ekip: who works now, a day, the week; Personel see hours but no pay.
// Synthetic people only.

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/pos_api.dart' show NohutApi;
import 'package:nohut_personel/staff_plan_form.dart';
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/team_week.dart';
import 'package:nohut_personel/work_page.dart' show WorkFormat, WorkPage;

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
    expect(says('team-cell-3-${WorkFormat.addDays(next, 5)}', '12:00'), findsOneWidget);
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
    await t.tap(k('team-pick-3'));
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

  testWidgets('Yönetici plans several days of an employee, also the next weeks (owner 2026-12-24)', (t) async {
    final (cloud, _) = await open(t, 'yonetici', (l) => Scaffold(body: TeamScope(link: l, builder: (_, w) => ListView(padding: const EdgeInsets.all(12), children: [
      TeamPlanCard(weeks: w)]))));
    final next = WorkFormat.addDays(WorkFormat.mondayOf(cloud.day()), 7);
    await t.tap(k('team-plan-next'));
    await settle(t);
    await t.tap(k('team-pick-2'));
    await settle(t);
    await t.tap(k('team-plan-add-2'));
    await settle(t);
    // Who else is there, on every open day; not the person this is for.
    expect(k('colleague-3-$next'), findsOneWidget);
    expect(k('colleague-2-$next'), findsNothing);
    // Nothing chosen: a word about it, no command.
    await t.tap(k('staff-plan-save'));
    await settle(t);
    expect(k('staff-plan-error'), findsOneWidget);
    await t.tap(k('staff-plan-all'));
    await t.pump();
    await t.tap(k('staff-plan-time-10:30–21:30'));
    await t.pump();
    await shot(t, 'staff-plan');
    await t.tap(k('staff-plan-save'));
    await settle(t, 14);
    expect(k('staff-plan-form'), findsNothing);
    final sent = [for (final c in cloud.commands) if (c['p_action'] == 'staff_plan_save') c['p_payload'] as Map];
    expect(sent.map((p) => p['date']).toSet(), {for (var i = 0; i < 7; i++) WorkFormat.addDays(next, i)});
    expect(sent.every((p) => p['employeeId'] == 2 && p['start'] == '10:30' && p['end'] == '21:30'), isTrue);
    // A day that is planned is changed, not planned twice.
    expect(sent.any((p) => p['id'] != null && p['expectedUpdatedAt'] != null && !p.containsKey('repeatWeeks')), isTrue);
  });

  testWidgets('My own Vardiya form shows the colleagues of that day (owner 2026-12-24)', (t) async {
    final (cloud, _) = await open(t, 'personel', (l) => WorkPage(api: NohutApi()..cloud = l, add: 'plan'));
    await settle(t, 14);
    expect(k('colleagues'), findsOneWidget);
    expect(k('colleague-2-${cloud.day()}'), findsOneWidget);
    expect(find.descendant(of: k('colleagues'), matching: find.textContaining('₺')), findsNothing);
    await shot(t, 'my-plan');
    await t.tapAt(const Offset(20, 20));
    await settle(t);
    expect(k('colleagues'), findsNothing);
  });

  testWidgets('Two people change places on a day with one tap, and back (owner 2026-12-26)', (t) async {
    final (cloud, _) = await open(t, 'personel', (l) => TeamPage(link: l));
    final today = cloud.day(), day = WorkFormat.addDays(WorkFormat.mondayOf(today), 7);
    // People who already work today keep their hours.
    expect(find.byIcon(Icons.swap_vert), findsNothing);
    for (var d = today; d != day; d = WorkFormat.addDays(d, 1)) {
      await t.tap(k('team-day-next'));
      await settle(t, 2);
    }
    await settle(t);
    await shot(t, 'team-swap');
    await t.tap(k('team-swap-3-2'));
    await settle(t, 14);
    List<Map> sent() => [for (final c in cloud.commands) if (c['p_action'] == 'staff_plan_save') c['p_payload'] as Map];
    expect(sent().map((p) => (p['employeeId'], p['id'], p['date'], p['start'], p['end'])).toList(),
        [(3, 'a0', day, '18:00', '01:00'), (2, 'b0', day, '10:00', '18:00')]);
    // No question was asked, and it can be put back.
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('✓ Vardiyalar yer değiştirdi.'), findsOneWidget);
    expect(find.text('Geri al'), findsOneWidget);
    // The hours of each are now those of the other.
    expect(find.descendant(of: k('team-day-person-2'), matching: find.textContaining('10:00–18:00')), findsOneWidget);
    expect(k('team-swap-2-3'), findsOneWidget);
    await shot(t, 'team-swapped');
    await t.tap(find.text('Geri al'));
    await settle(t, 14);
    expect(sent().skip(2).map((p) => (p['employeeId'], p['id'], p['start'], p['end'])).toList(),
        [(3, 'a0', '10:00', '18:00'), (2, 'b0', '18:00', '01:00')]);
    expect(sent()[2]['expectedUpdatedAt'], isNot(sent()[0]['expectedUpdatedAt']));
    expect(k('team-swap-3-2'), findsOneWidget);
    // The third day: one of them is off, nothing to swap.
    await t.tap(k('team-day-${WorkFormat.addDays(day, 2)}'));
    await settle(t);
    expect(find.byIcon(Icons.swap_vert), findsNothing);
  });

  test('a swap moves only the hours; put back gives the old ones; a started or copied day stays', () {
    TeamPerson who(int id, String from, String to, {bool locked = false, List work = const []}) => TeamPerson({'id': id, 'name': 'P$id', 'work': work, 'plans': [
      {'id': 'p$id', 'updatedAt': 'u$id', 'date': '2027-01-11', 'start': from, 'end': to, 'endsNextDay': false, 'dayOff': false, 'note': 'n$id', if (locked) 'locked': true}]});
    bool can(TeamPerson a, TeamPerson b, [String today = '2027-01-11']) => canSwapShifts(TeamWeek('2027-01-11', today, [a, b]), a, b, '2027-01-11');
    final a = who(1, '10:30', '16:30'), b = who(2, '16:30', '21:30');
    expect(can(a, b), isTrue);
    expect(swapShiftCommands(a, b, '2027-01-11').map((c) => (c['employeeId'], c['id'], c['expectedUpdatedAt'], c['start'], c['end'], c['note'])).toList(),
        [(1, 'p1', 'u1', '16:30', '21:30', 'n1'), (2, 'p2', 'u2', '10:30', '16:30', 'n2')]);
    expect(can(a, b, '2027-01-12'), isFalse);
    expect(can(a, who(2, '10:30', '16:30')), isFalse);
    expect(can(a, who(2, '16:30', '21:30', locked: true)), isFalse);
    expect(can(a, who(2, '16:30', '21:30', work: [{'start': '2027-01-11T07:30:00Z', 'end': null}])), isFalse);
    // In Türkiye this shift began yesterday and continues after midnight.
    expect(can(a, who(2, '16:30', '21:30', work: [{'start': '2027-01-10T20:00:00Z', 'end': null}])), isFalse);
    expect(can(a, who(2, '16:30', '21:30', work: [{'start': '2027-01-10T20:00:00Z', 'end': '2027-01-10T22:00:00Z'}])), isFalse);
    expect(can(a, who(2, '16:30', '21:30', work: [{'start': '2027-01-10T19:00:00Z', 'end': '2027-01-10T20:00:00Z'}])), isTrue);
  });

  testWidgets('Personel plans for a colleague too', (t) async {
    await open(t, 'personel', (l) => Scaffold(body: TeamScope(link: l, builder: (_, w) => ListView(children: [TeamPlanCard(weeks: w)]))));
    await t.tap(k('team-pick-2'));
    await settle(t);
    expect(k('team-plan-add-2'), findsOneWidget);
  });

  test('five weeks off are seven commands; a planned day in between is changed', () {
    List<Map<String, dynamic>> plan(Map<String, dynamic>? Function(String) old) => staffPlanCommands(employeeId: 2, repeat: 4, dayOff: true, existing: old,
        days: [for (var i = 0; i < 7; i++) WorkFormat.addDays('2027-01-11', i)]);
    final all = plan((_) => null);
    expect(all.map((c) => (c['date'], c['repeatWeeks'])).toList(), [for (var i = 11; i < 18; i++) ('2027-01-$i', 4)]);
    final one = plan((d) => d == '2027-01-25' ? {'id': 'p9', 'updatedAt': 'u'} : null).where((c) => WorkFormat.mondayOf('${c['date']}') == c['date']).toList();
    expect(one.map((c) => (c['date'], c['repeatWeeks'], c['id'])).toList(), [('2027-01-11', 1, null), ('2027-01-25', null, 'p9'), ('2027-02-01', 1, null)]);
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
