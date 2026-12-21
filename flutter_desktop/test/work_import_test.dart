import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/overview_panel.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/work_import.dart';
import 'package:nohut_falafel_desktop/workforce.dart';

// Synthetic staff and hours only.
Json state() => {
  ...emptyPosState(),
  'employees': [
    {'id': 1, 'name': 'Demo Sahip', 'role': 'Yönetici', 'active': true},
    {'id': 7, 'name': 'Demo Personel', 'role': 'Personel', 'active': true},
  ],
  'shifts': <dynamic>[],
};

final now = DateTime.utc(2026, 12, 21, 13);
// Mon 21 Dec 16:00 Istanbul

int total(List<WorkImportRow> rows, String week) => rows
    .where((r) => weekStartOf(r.date) == week)
    .fold(0, (a, r) => a + r.minutes);

void main() {
  setUp(() => windowsOwnerEmployeeIds = () => const [1]);
  test('reads headings, day lines, brackets, notes and chat prefixes', () {
    const msg = '[21/12/2026 16:18:44] ~Demo: 9. hafta\n'
        'Pazartesi: 12:20–20:36\nCuma -\nCumartesi: 11:10–18:05\nPazar: 12:07–17:05\n'
        'Toplam: 20,15 saat\nToplam ücret: 2.015 TL\n'
        '10. hafta (14–20 Aralık)\n'
        'Salı (11:05 - 16:00)\nPerşembe 16:15 (Makbul’daydım) - 21:15 (5s)\n'
        'Cuma: 10:00–22:07\nŞakarlar: 534,19 TL\nCuma günü aldığım: −100 TL';
    final p = parseWorkMessage(msg, today: '2026-12-21');
    expect(p.firstWeekNo, 9);
    expect(p.suggestedMonday, '2026-12-07');
    expect(p.lines.map((l) => '${l.weekNo}/${l.weekday} ${l.start}-${l.end}'), [
      '9/0 12:20-20:36', '9/5 11:10-18:05', '9/6 12:07-17:05',
      '10/1 11:05-16:00', '10/3 16:15-21:15', '10/4 10:00-22:07',
    ]);
    final plan = planWorkImport(state(), 7, p, p.suggestedMonday!, now: now);
    expect(plan.first.date, '2026-12-07');
    expect(plan.last.date, '2026-12-18');
    expect(total(plan, '2026-12-07'), 20 * 60 + 9);
  });

  test('adds new, closes open, skips same and conflicts; audited', () {
    final s = state();
    (s['shifts'] as List).addAll([
      {'id': 'a', 'employeeId': 7, 'start': instantOf('2026-12-14', '16:22').toIso8601String(),
        'end': instantOf('2026-12-14', '20:41').toIso8601String(), 'source': 'manual',
        'updatedAt': '2026-12-14T18:00:00.000Z', 'corrections': []},
      {'id': 'b', 'employeeId': 7, 'start': instantOf('2026-12-18', '10:00').toIso8601String(),
        'end': null, 'source': 'manual', 'updatedAt': '2026-12-18T07:00:00.000Z', 'corrections': []},
      {'id': 'c', 'employeeId': 7, 'start': instantOf('2026-12-16', '12:00').toIso8601String(),
        'end': instantOf('2026-12-16', '13:00').toIso8601String(), 'source': 'manual',
        'updatedAt': '2026-12-16T10:00:00.000Z', 'corrections': []},
    ]);
    const msg = 'Pazartesi 16:22 - 20:41\nÇarşamba 12:12–14:25\nCuma 10:00–22:07\n'
        'Pazar 10:50–17:05\nPazartesi 12:00 - 23:00\nPazar 10:50–17:05';
    final p = parseWorkMessage(msg, today: '2026-12-21');
    final plan = planWorkImport(s, 7, p, '2026-12-14', now: now);
    expect(plan.map((r) => r.action.name),
        ['same', 'conflict', 'close', 'add', 'conflict', 'duplicate']);
    expect(applyWorkImport(s, 7, plan, by: 'Yönetici (Windows POS)', now: now), 2);
    final rows = asMaps(s['shifts']);
    final closed = rows.firstWhere((r) => r['id'] == 'b');
    expect(closed['end'], instantOf('2026-12-18', '22:07').toIso8601String());
    final close = asMaps(closed['corrections']).single;
    expect(close['reason'], contains('Yönetici'));
    // Supabase needs a real employee behind every audit entry (owner).
    expect(close['byId'], 1);
    expect((close['before'] as Map).containsKey('breakMinutes'), isFalse);
    final added = rows.firstWhere((r) => '${r['id']}'.startsWith('mw_imp_'));
    expect(added['source'], 'manual');
    expect(workMinutes(added), 6 * 60 + 15);
    expect(added['note'], 'Yönetici aktarımı');
    expect(added['corrections'], isEmpty);
    // Running the same message again changes nothing.
    final again = planWorkImport(s, 7, p, '2026-12-14', now: now);
    expect(again.where((r) => r.action == WorkImportAction.add ||
        r.action == WorkImportAction.close), isEmpty);
  });

  test('Mesai CSV: team file, own rows only, dd.mm.yyyy dates', () {
    const csv = '\uFEFFPersonel,Tarih,Başlangıç,Bitiş\n'
        'Demo Personel,2026-12-14,12:00,22:05\n'
        'Başka Kişi,2026-12-14,12:00,22:05\n'
        'demo personel,15.12.2026,11:05,16:00\n';
    final r = parseWorkCsv(csv, employeeName: 'Demo Personel')!;
    expect(r.otherRows, 1);
    final plan = planWorkImport(state(), 7, r.message, '2000-01-03', now: now);
    expect(plan.map((p) => '${p.date} ${p.action.name}'),
        ['2026-12-14 add', '2026-12-15 add']);
    expect(total(plan, '2026-12-14'), 10 * 60 + 5 + 4 * 60 + 55);
    expect(parseWorkCsv('Pazartesi 12:00 - 13:00', employeeName: 'x'), isNull);
    expect(() => parseWorkCsv('Personel,Tarih,Başlangıç,Bitiş\nDemo Personel,dün,12,13',
        employeeName: 'Demo Personel'), throwsFormatException);
  });

  test('manager correction and void keep before/after and reason', () {
    final s = state();
    (s['shifts'] as List).add({'id': 'x', 'employeeId': 7,
      'start': instantOf('2026-12-14', '16:22').toIso8601String(),
      'end': instantOf('2026-12-14', '20:41').toIso8601String(), 'source': 'manual',
      'breakMinutes': 0, 'updatedAt': 'v1', 'corrections': []});
    managerCorrectWork(s, shiftId: 'x', expectedUpdatedAt: 'v1', date: '2026-12-15',
        start: '16:22', end: '20:41', reason: 'Gün yanlış', by: 'Yönetici', now: now);
    final r = asMaps(s['shifts']).single;
    expect(istanbulDayOfInstant(DateTime.parse('${r['start']}')), '2026-12-15');
    final c = asMaps(r['corrections']).single;
    expect(c['reason'], 'Yönetici düzeltmesi: Gün yanlış');
    expect((c['before'] as Map)['start'], instantOf('2026-12-14', '16:22').toIso8601String());
    expect(() => managerCorrectWork(s, shiftId: 'x', expectedUpdatedAt: 'v1', date: '2026-12-15',
        start: '16:00', end: '20:00', reason: 'r', by: 'Y', now: now), throwsFormatException);
    expect(() => managerCorrectWork(s, shiftId: 'x', expectedUpdatedAt: '${r['updatedAt']}',
        date: '2026-12-15', start: '16:00', end: '20:00', reason: ' ', by: 'Y', now: now),
        throwsFormatException);
    managerVoidWork(s, shiftId: 'x', expectedUpdatedAt: '${r['updatedAt']}',
        reason: 'Çift kayıt', by: 'Yönetici', now: now);
    final v = asMaps(s['shifts']).single;
    expect(v['voided'], isTrue);
    final audits = asMaps(v['corrections']);
    expect(audits.length, 2);
    expect(audits.every((a) => a['byId'] == 1), isTrue);
    expect(audits.last['reason'], 'İptal: Çift kayıt');
  });

  test('same times on the neighbouring day are flagged, not added twice', () {
    final s = state();
    (s['shifts'] as List).add({'id': 'm', 'employeeId': 7,
      'start': instantOf('2026-12-14', '16:22').toIso8601String(),
      'end': instantOf('2026-12-14', '20:41').toIso8601String(), 'source': 'manual'});
    final p = parseWorkMessage('Salı 16:22 - 20:41', today: '2026-12-21');
    final plan = planWorkImport(s, 7, p, '2026-12-14', now: now);
    expect(plan.single.action, WorkImportAction.shifted);
    expect(applyWorkImport(s, 7, plan, by: 'Y', now: now), 0);
  });

  test('future hours are never added', () {
    final p = parseWorkMessage('Pazartesi 12:00 - 22:00', today: '2026-12-21');
    final plan = planWorkImport(state(), 7, p, '2026-12-21', now: now);
    expect(plan.single.action, WorkImportAction.future);
  });

  testWidgets('dialog previews and adds', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final s = state();
    var edits = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WorkImportDialog(
      state: s, employee: asMaps(s['employees']).last, now: now,
      edit: (change) { change(s); edits++; return true; }))));
    await tester.enterText(find.byKey(const ValueKey('work-import-text')),
        '10. hafta (14–20 Aralık)\nSalı 16:22 - 20:41\nPazar 10:50 - 17:05');
    await tester.tap(find.byKey(const ValueKey('work-import-read')));
    await tester.pumpAndSettle();
    expect(find.textContaining('toplam 10 sa 34 dk'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('work-import-apply')));
    await tester.pumpAndSettle();
    expect(edits, 1);
    expect(asMaps(s['shifts']).length, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Genel Bakış week roster shows Vardiya and exact Mesai', (tester) async {
    final s = state();
    s['shiftPlans'] = [
      {'id': 'p1', 'employeeId': 7, 'employeeName': 'Demo Personel', 'date': '2026-12-15',
        'start': '11:00', 'end': '16:00'},
    ];
    (s['shifts'] as List).add({'id': 'w1', 'employeeId': 7,
      'start': instantOf('2026-12-15', '11:05').toIso8601String(),
      'end': instantOf('2026-12-15', '16:02').toIso8601String(), 'source': 'manual'});
    Json? opened;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: WeekRoster(
      state: s, businessDay: '2026-12-17', onOpen: (e) => opened = e)))));
    expect(find.text('Vardiya 11:00–16:00'), findsOneWidget);
    expect(find.text('Mesai 11:05–16:02'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('roster-total-7'))).data, '4s 57dk');
    await tester.tap(find.byKey(const ValueKey('roster-person-7')));
    expect(opened?['id'], 7);
    expect(find.byKey(const ValueKey('roster-bar-w1')), findsOneWidget);
    // Swipe right → previous week (no records there).
    await tester.fling(find.byKey(const ValueKey('overview-week-roster')), const Offset(400, 0), 1000);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('roster-range'))).data, '07.12 – 13.12');
    expect(find.text('Bu hafta Vardiya veya Mesai kaydı yok.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('roster-next')));
    await tester.pumpAndSettle();
    expect(find.text('Mesai 11:05–16:02'), findsOneWidget);
  });

  testWidgets('team CSV adds every employee in one go; unknown names listed', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final s = state();
    (s['employees'] as List).add({'id': 8, 'name': 'İkinci Kişi', 'role': 'Personel', 'active': true});
    var edits = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TeamWorkImportDialog(
      state: s, now: now, pickFile: () async => 'Personel,Tarih,Başlangıç,Bitiş\n'
          'Demo Personel,2026-12-14,12:00,22:05\n'
          'ikinci kişi,2026-12-15,11:05,16:00\n'
          'Yok Böyle,2026-12-15,11:05,16:00\n',
      edit: (change) { change(s); edits++; return true; }))));
    await tester.tap(find.byKey(const ValueKey('team-work-pick')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('team-work-person-7')), findsOneWidget);
    expect(find.byKey(const ValueKey('team-work-person-8')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('team-work-unknown'))).data, contains('Yok Böyle'));
    await tester.tap(find.byKey(const ValueKey('team-work-apply')));
    await tester.pumpAndSettle();
    expect(edits, 1);
    expect(asMaps(s['shifts']).map((r) => r['employeeId']).toSet(), {7, 8});
    expect(tester.takeException(), isNull);
  });
}
