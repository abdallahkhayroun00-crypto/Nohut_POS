import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/lan_auth_gate.dart';
import 'package:nohut_falafel_desktop/lan_server.dart';
import 'package:nohut_falafel_desktop/local_accounts.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/payroll.dart' show payrollStatus;
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/shifts.dart' show correctShift;
import 'package:nohut_falafel_desktop/workforce.dart';

void main() {
  late Directory dir;
  late PosStore store;
  late int ayse, mehmet;
  // Friday 2026-11-20 15:00 Istanbul.
  final now = DateTime.utc(2026, 11, 20, 12);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nohut-workforce');
    store = PosStore(databaseFile: '${dir.path}/db');
    final people = asMaps(store.read().data['employees']);
    ayse = people[0]['id'] as int;
    mehmet = people[1]['id'] as int;
  });
  tearDown(() {
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  Json plan(String id, Map<String, dynamic> p, {int? actor, bool manager = false}) =>
      applyPlanCommand(store, {'requestId': id, 'action': 'plan_save', ...p},
          actorId: actor ?? ayse, actorName: 'ayse', manager: manager, now: now);
  Json work(String id, Map<String, dynamic> p, {int? actor}) =>
      applyWorkCommand(store, {'requestId': id, ...p}, actorId: actor ?? ayse, actorName: 'ayse', now: now);

  test('manual long plan and work are accepted without approval or automatic attendance', () {
    plan('plan-long-01', {'date': '2026-11-21', 'start': '05:00', 'end': '23:00', 'breakMinutes': 60});
    final p = shiftPlansOf(store.read().data).single;
    expect(planMinutes(p), 18 * 60);
    expect(p['breakMinutes'], 0);
    expect(p.containsKey('approved'), false);
    expect(asMaps(store.read().data['shifts']), isEmpty);
    work('work-long-01', {'action': 'work_save', 'date': '2026-11-18',
      'start': '05:00', 'end': '23:00', 'breakMinutes': 60});
    final w = asMaps(store.read().data['shifts']).single;
    expect(workMinutes(w), 18 * 60);
    expect(w['breakMinutes'], 0);
    expect(w['source'], 'manual');
    expect(w.containsKey('approved'), false);
  });

  test('today a shift can start with only Başlangıç; Bitiş is added later', () {
    final r = work('work-open-01', {'action': 'work_save', 'date': '2026-11-20', 'start': '10:00', 'end': null});
    var w = asMaps(store.read().data['shifts']).single;
    expect(w['end'], isNull);
    expect(workMinutes(w), 0);
    // Another open start the same day overlaps the running one.
    expect(() => work('work-open-02', {'action': 'work_save', 'date': '2026-11-20', 'start': '11:00'}),
        throwsFormatException);
    // A past day still needs both times.
    expect(() => work('work-open-03', {'action': 'work_save', 'date': '2026-11-19', 'start': '10:00'}),
        throwsFormatException);
    // A future start is refused.
    expect(() => work('work-open-04', {'action': 'work_save', 'date': '2026-11-20', 'start': '18:00', 'end': ''}),
        throwsFormatException);
    work('work-open-05', {'action': 'work_save', 'id': r['id'], 'expectedUpdatedAt': r['updatedAt'],
      'date': '2026-11-20', 'start': '10:00', 'end': '14:30'});
    w = asMaps(store.read().data['shifts']).single;
    expect(workMinutes(w), 270);
  });

  group('Vardiya', () {
    test('own future plans, overnight, overlap warning, repeat, no approval', () {
      final r = plan('plan-0001', {'date': '2026-11-21', 'start': '18:00', 'end': '02:00', 'breakMinutes': 30});
      final p = shiftPlansOf(store.read().data).single;
      expect(p['endsNextDay'], true);
      expect(planMinutes(p), 8 * 60);
      expect(p.containsKey('approved'), false);
      expect(r['ids'], hasLength(1));
      // Overlapping own plan needs confirmation; nothing is saved until then.
      expect(() => plan('plan-0002', {'date': '2026-11-21', 'start': '20:00', 'end': '23:00'}),
          throwsA(isA<OverlapWarning>()));
      expect(shiftPlansOf(store.read().data), hasLength(1));
      plan('plan-0003', {'date': '2026-11-21', 'start': '20:00', 'end': '23:00', 'confirmOverlap': true});
      expect(shiftPlansOf(store.read().data), hasLength(2));
      // A coworker overlapping is fine (no warning).
      plan('plan-0004', {'date': '2026-11-21', 'start': '18:00', 'end': '22:00'}, actor: mehmet);
      // Bounded repeat.
      plan('plan-0005', {'date': '2026-11-23', 'start': '10:00', 'end': '16:00', 'repeatWeeks': 2});
      expect(shiftPlansOf(store.read().data).where((p) => p['start'] == '10:00').map((p) => p['date']),
          ['2026-11-23', '2026-11-30', '2026-12-07']);
      expect(() => plan('plan-0006', {'date': '2026-11-23', 'start': '10:00', 'end': '16:00', 'repeatWeeks': 9}),
          throwsFormatException);
    });

    test('past dates refused for staff; editing others needs shifts.manage; audited', () {
      expect(() => plan('plan-0101', {'date': '2026-11-19', 'start': '10:00', 'end': '16:00'}), throwsFormatException);
      plan('plan-0102', {'date': '2026-11-22', 'start': '10:00', 'end': '16:00'});
      final p = shiftPlansOf(store.read().data).single;
      expect(() => applyPlanCommand(store, {'requestId': 'plan-0103', 'action': 'plan_cancel', 'id': p['id'],
          'expectedUpdatedAt': p['updatedAt'], 'employeeId': ayse}, actorId: mehmet, actorName: 'mehmet', now: now),
          throwsFormatException);
      applyPlanCommand(store, {'requestId': 'plan-0104', 'action': 'plan_save', 'id': p['id'],
          'expectedUpdatedAt': p['updatedAt'], 'employeeId': ayse, 'date': '2026-11-22', 'start': '12:00', 'end': '18:00'},
          actorId: mehmet, actorName: 'mudur', manager: true, now: now);
      final edited = shiftPlansOf(store.read().data).single;
      expect(edited['start'], '12:00');
      expect((edited['history'] as List).single['before']['start'], '10:00');
      expect((edited['history'] as List).single['by'], 'mudur');
      // Stale version is a conflict, not an overwrite.
      expect(() => applyPlanCommand(store, {'requestId': 'plan-0105', 'action': 'plan_cancel', 'id': p['id'],
          'expectedUpdatedAt': p['updatedAt']}, actorId: ayse, actorName: 'ayse', now: now),
          throwsA(isA<WorkforceConflict>()));
    });

    test('shared schedule shows names and times only', () {
      plan('plan-0201', {'date': '2026-11-22', 'start': '10:00', 'end': '16:00', 'note': 'özel not'});
      final seen = sharedSchedule(store.read().data, '2026-11-16', '2026-11-22', viewerId: mehmet).single;
      expect(seen.containsKey('note'), false);
      expect(seen['employeeName'], isNotNull);
      expect(sharedSchedule(store.read().data, '2026-11-16', '2026-11-22', viewerId: ayse).single['note'], 'özel not');
    });

    test('copy last week into this week skips past days and clashes', () {
      plan('plan-0301', {'date': '2026-11-16', 'start': '10:00', 'end': '16:00'}, manager: true);
      plan('plan-0302', {'date': '2026-11-21', 'start': '10:00', 'end': '16:00'});
      plan('plan-0303', {'date': '2026-11-14', 'start': '10:00', 'end': '16:00'}, manager: true);
      // From week of 11-09 → week of 11-16 (staff): 11-14 → 11-21 clashes, others none.
      final r = applyPlanCommand(store, {'requestId': 'plan-0304', 'action': 'plan_copy_week',
        'fromWeekStart': '2026-11-09', 'toWeekStart': '2026-11-16'}, actorId: ayse, actorName: 'ayse', now: now);
      expect(r['ids'], isEmpty);
      expect(r['skipped'], 1);
      final r2 = applyPlanCommand(store, {'requestId': 'plan-0305', 'action': 'plan_copy_week',
        'fromWeekStart': '2026-11-16', 'toWeekStart': '2026-11-23'}, actorId: ayse, actorName: 'ayse', now: now);
      expect(r2['ids'], hasLength(2));
    });
  });

  group('Mesai', () {
    test('a stale employee form cannot overwrite a manager correction (Codex #39)', () {
      final r = work('work-corr-1', {'action': 'work_save', 'date': '2026-11-18', 'start': '09:00', 'end': '17:00', 'breakMinutes': 30});
      final version = r['updatedAt'];
      final id = r['id'];
      correctShift(store, {'requestId': 'fix_stale_00000001', 'staffId': mehmet, 'shiftId': id,
        'end': asMaps(store.read().data['shifts']).single['end'], 'reason': 'Kontrol'});
      final after = asMaps(store.read().data['shifts']).single;
      expect(after['updatedAt'], isNot(version));
      expect(() => work('work-corr-2', {'action': 'work_save', 'id': id, 'expectedUpdatedAt': version,
          'date': '2026-11-18', 'start': '09:00', 'end': '18:00', 'breakMinutes': 30}),
          throwsA(isA<WorkforceConflict>()));
    });

    test('payday follows the configured offset, the same one reminders use', () {
      final s = store.read();
      final data = {...s.data, 'settings': {...(s.data['settings'] as Map? ?? {}), 'payrollReminders': {'paydayOffset': 8}}};
      store.replace(data, s.revision);
      expect(payrollStatus(store.read().data, ayse, '2026-11-16', today: '2026-11-25')['dueDate'], '2026-11-24');
      expect(payrollStatus(store.read().data, ayse, '2026-11-16', today: '2026-11-25', paydayOffset: 7)['dueDate'], '2026-11-23');
    });

    test('manual own entry incl. past day, overnight, break; no future, no overlap', () {
      work('work-0001', {'action': 'work_save', 'date': '2026-11-18', 'start': '17:00', 'end': '01:30', 'breakMinutes': 30});
      final s = store.read().data;
      final rec = asMaps(s['shifts']).single;
      expect(rec['source'], 'manual');
      expect(workMinutes(rec), 8 * 60 + 30);
      expect(() => work('work-0002', {'action': 'work_save', 'date': '2026-11-20', 'start': '14:00', 'end': '18:00'}),
          throwsFormatException, reason: 'future end');
      expect(() => work('work-0003', {'action': 'work_save', 'date': '2026-11-18', 'start': '23:00', 'end': '23:59'}),
          throwsFormatException, reason: 'overlap');
      // Old clients may send break fields; new records must always count the full interval.
      work('work-0004', {'action': 'work_save', 'date': '2026-11-17', 'start': '10:00', 'end': '11:00', 'breakMinutes': 60});
      expect(workMinutes(asMaps(store.read().data['shifts']).last), 60);
      // Duplicate request (lost ACK) saves once.
      work('work-0005', {'action': 'work_save', 'date': '2026-11-19', 'start': '10:00', 'end': '14:00'});
      work('work-0005', {'action': 'work_save', 'date': '2026-11-19', 'start': '10:00', 'end': '14:00'});
      expect(asMaps(store.read().data['shifts']), hasLength(3));
    });

    test('edit keeps previous values; void with reason; nothing automatic; own only', () {
      work('work-0101', {'action': 'work_save', 'date': '2026-11-19', 'start': '10:00', 'end': '14:00'});
      final rec = asMaps(store.read().data['shifts']).single;
      work('work-0102', {'action': 'work_save', 'id': rec['id'], 'expectedUpdatedAt': rec['updatedAt'],
        'date': '2026-11-19', 'start': '09:30', 'end': '14:00'});
      final edited = asMaps(store.read().data['shifts']).single;
      expect(hmOf(DateTime.parse('${edited['start']}')), '09:30');
      expect((edited['corrections'] as List).single['before']['start'], rec['start']);
      expect(() => applyWorkCommand(store, {'requestId': 'work-0103', 'action': 'work_void', 'id': rec['id'],
          'expectedUpdatedAt': edited['updatedAt'], 'reason': 'x'}, actorId: mehmet, actorName: 'm', now: now),
          throwsA(isA<WorkforceConflict>()), reason: 'someone else cannot touch it');
      expect(() => work('work-0104', {'action': 'work_void', 'id': rec['id'], 'expectedUpdatedAt': edited['updatedAt']}),
          throwsFormatException, reason: 'reason required');
      work('work-0105', {'action': 'work_void', 'id': rec['id'], 'expectedUpdatedAt': edited['updatedAt'], 'reason': 'Yanlış gün'});
      final voided = asMaps(store.read().data['shifts']).single;
      expect(voided['voided'], true);
      expect(workMinutes(voided), 0);
      // Planned shifts never create actual hours.
      plan('plan-0106', {'date': '2026-11-21', 'start': '10:00', 'end': '16:00'});
      expect(asMaps(store.read().data['shifts']), hasLength(1));
    });

    test('weekly submission: Taslak → Gönderildi → Değişti → resend; no-work week', () {
      String status() => weekStatus(store.read().data, ayse, '2026-11-16')['status'] as String;
      expect(status(), 'Taslak');
      expect(() => submitWeek(store, {'requestId': 'week-0001', 'weekStart': '2026-11-16'}, actorId: ayse, now: now),
          throwsFormatException, reason: 'nothing to send');
      work('work-0201', {'action': 'work_save', 'date': '2026-11-17', 'start': '10:00', 'end': '18:00', 'breakMinutes': 30});
      submitWeek(store, {'requestId': 'week-0002', 'weekStart': '2026-11-16'}, actorId: ayse, now: now);
      expect(status(), 'Gönderildi');
      expect(weekStatus(store.read().data, ayse, '2026-11-16')['minutes'], 480);
      final rec = asMaps(store.read().data['shifts']).single;
      work('work-0202', {'action': 'work_save', 'id': rec['id'], 'expectedUpdatedAt': rec['updatedAt'],
        'date': '2026-11-17', 'start': '10:00', 'end': '19:00', 'breakMinutes': 30},);
      // Edits after sending are allowed, flagged, and need sending again.
      final later = now.add(const Duration(minutes: 1));
      expect(status(), 'Değişti');
      submitWeek(store, {'requestId': 'week-0003', 'weekStart': '2026-11-16'}, actorId: ayse, now: later);
      expect(status(), 'Gönderildi');
      final row = timesheetWeeksOf(store.read().data).single;
      expect((row['history'] as List).map((h) => h['minutes']), [480, 540]);
      // A week without work is marked explicitly, never assumed zero.
      expect(() => submitWeek(store, {'requestId': 'week-0004', 'weekStart': '2026-11-16', 'noWork': true}, actorId: ayse, now: later),
          throwsFormatException);
      submitWeek(store, {'requestId': 'week-0005', 'weekStart': '2026-11-09', 'noWork': true}, actorId: mehmet, now: later);
      expect(weekStatus(store.read().data, mehmet, '2026-11-09')['status'], 'Çalışma yok');
      expect(teamWeek(store.read().data, '2026-11-16').firstWhere((t) => t['employeeId'] == mehmet)['status'], 'Taslak');
    });
  });

  test('LAN /api/work needs an individual login; acting employee comes from the session', () async {
    final auth = LocalAuth(store.authDatabase, iterations: 1000);
    await auth.createUser(username: 'sahip', password: 'owner-pass-1', role: 'Yönetici', isOwner: true);
    final ayseUser = await auth.createUser(username: 'ayse', password: 'staff-pass-1', role: 'Personel', employeeId: ayse);
    await auth.createUser(username: 'mudur', password: 'mudur-pass-1', role: 'Müdür', employeeId: mehmet);
    final server = PosLanServer(store, port: 0, staffHtml: '<p>', yoneticiHtml: '<p>', authGate: LanAuthGate(auth));
    await server.start();
    addTearDown(() async { await server.stop(); server.dispose(); });
    Future<(int, Map)> call(String m, String path, {Object? body, String? cookie}) async {
      final c = HttpClient();
      try {
        final r = await c.openUrl(m, Uri.parse('http://127.0.0.1:${server.port}$path'));
        if (cookie != null) r.headers.set(HttpHeaders.cookieHeader, cookie);
        if (body != null) { r.headers.contentType = ContentType.json; r.write(jsonEncode(body)); }
        final res = await r.close();
        return (res.statusCode, jsonDecode(await res.transform(utf8.decoder).join()) as Map);
      } finally { c.close(force: true); }
    }
    Future<String> login(String u, String p, String client) async {
      final c = HttpClient();
      try {
        final r = await c.openUrl('POST', Uri.parse('http://127.0.0.1:${server.port}/api/auth/login'));
        r.headers.contentType = ContentType.json;
        r.write(jsonEncode({'username': u, 'password': p, 'deviceId': 'device-$u-000000', 'client': client}));
        final res = await r.close();
        await res.drain<void>();
        return res.headers.value(HttpHeaders.setCookieHeader)!.split(';').first;
      } finally { c.close(force: true); }
    }
    // Legacy shared panel mode is still on, but /api/work needs a person.
    auth.setSetting('lan_login_required', '0');
    expect(auth.lanLoginRequired, false);
    expect((await call('GET', '/api/work/week')).$1, 401);
    final staff = await login('ayse', 'staff-pass-1', 'personel');
    final today = dayOf(istanbulNow(DateTime.now()));
    final yesterday = addDays(today, -1);
    // Pretending to be someone else is ignored for actual hours.
    final (w1, b1) = await call('POST', '/api/work/write', cookie: staff, body: {'requestId': 'lan-work-0001',
      'action': 'work_save', 'employeeId': mehmet, 'date': yesterday, 'start': '10:00', 'end': '12:00'});
    expect(w1, 200, reason: '$b1');
    final rec = asMaps(store.read().data['shifts']).single;
    expect(rec['employeeId'], ayse);
    final (wk, wb) = await call('GET', '/api/work/week?weekStart=$yesterday', cookie: staff);
    expect(wk, 200);
    expect(((wb['week'] as Map)['work'] as List), hasLength(1));
    // Asking for another employee's week (hours, pay, rate) returns your own.
    final (spy, sb) = await call('GET', '/api/work/week?weekStart=$yesterday&employeeId=$mehmet', cookie: staff);
    expect(spy, 200);
    expect(((sb['week'] as Map)['employee'] as Map)['id'], ayse);
    expect(sb['self'], true);
    // Performansım: own numbers only, range chosen by the phone.
    final (pf, pb) = await call('GET', '/api/work/performance?range=week', cookie: staff);
    expect(pf, 200);
    expect((pb['performance'] as Map)['range'], 'week');
    expect((pb['performance'] as Map)['collectionsAttributed'], false);
    expect((await call('GET', '/api/work/performance')).$1, 401);
    // Hızlı Gider (§24.8): Personel needs the explicit grant.
    final expense = {'requestId': 'lan-expense-0001', 'date': yesterday, 'storeBrand': 'BİM',
      'market': '', 'amountsCents': [12550, 4000], 'paymentMethod': 'Nakit', 'note': 'ekmek'};
    expect((await call('POST', '/api/work/expense', cookie: staff, body: expense)).$1, 403);
    expect((await call('GET', '/api/work/expenses', cookie: staff)).$1, 403);
    auth.setGrant(ayseUser, 'expenses.quick_add', true, actor: 'sahip');
    final (e1, eb) = await call('POST', '/api/work/expense', cookie: staff,
        body: {...expense, 'employeeId': mehmet});
    expect(e1, 200, reason: '$eb');
    expect(eb['totalCents'], 16550);
    // Retrying the same request does not add a second row.
    expect((await call('POST', '/api/work/expense', cookie: staff, body: expense)).$1, 200);
    final mats = asMaps((store.read().data['finance'] as Map)['materials'])
        .where((m) => m['note'] == 'ekmek').toList();
    expect(mats, hasLength(1));
    expect((mats.single['submittedByEmployeeId'], mats.single['recordType']), (ayse, 'quick'));
    final (g, gb) = await call('GET', '/api/work/expenses', cookie: staff);
    expect(g, 200);
    expect((gb['expenses'] as List).single['totalCents'], 16550);
    // Staff cannot edit or void through this route.
    expect((await call('POST', '/api/work/expense', cookie: staff,
        body: {...expense, 'requestId': 'lan-expense-0002', 'amountsCents': 'x'})).$1, 422);
    // Staff cannot see the team view or edit another person's plan.
    expect((await call('GET', '/api/work/team', cookie: staff)).$1, 403);
    final (p1, _) = await call('POST', '/api/work/write', cookie: staff, body: {'requestId': 'lan-plan-0001',
      'action': 'plan_save', 'employeeId': mehmet, 'date': addDays(today, 1), 'start': '10:00', 'end': '12:00'});
    expect(p1, 422);
    final manager = await login('mudur', 'mudur-pass-1', 'yonetici');
    final (t, tb) = await call('GET', '/api/work/team?client=yonetici&weekStart=$yesterday', cookie: manager);
    expect(t, 200);
    expect((tb['team'] as List).firstWhere((r) => r['employeeId'] == ayse)['minutes'], 120);
    // Overlap returns a confirmable warning.
    await call('POST', '/api/work/write', cookie: staff, body: {'requestId': 'lan-plan-0002',
      'action': 'plan_save', 'date': addDays(today, 1), 'start': '10:00', 'end': '14:00'});
    final (o, ob) = await call('POST', '/api/work/write', cookie: staff, body: {'requestId': 'lan-plan-0003',
      'action': 'plan_save', 'date': addDays(today, 1), 'start': '12:00', 'end': '16:00'});
    expect(o, 409);
    expect(ob['error'], 'overlap');
  });

  test('impossible calendar days are refused for Vardiya and Mesai', () {
    expect(() => plan('plan-bad-day-01', {'date': '2026-02-31', 'start': '10:00', 'end': '12:00'}), throwsFormatException);
    expect(() => work('work-bad-day-01', {'action': 'work_save', 'date': '2026-11-31', 'start': '10:00', 'end': '12:00'}),
        throwsFormatException);
    expect(shiftPlansOf(store.read().data), isEmpty);
  });

  test('Geri Bildirimler and Google are read-only views behind their own grants', () async {
    final auth = LocalAuth(store.authDatabase, iterations: 1000);
    await auth.createUser(username: 'sahip', password: 'owner-pass-1', role: 'Yönetici', isOwner: true);
    await auth.createUser(username: 'ayse', password: 'staff-pass-1', role: 'Personel', employeeId: ayse);
    await auth.createUser(username: 'mudur', password: 'mudur-pass-1', role: 'Müdür', employeeId: mehmet);
    final snap = store.read();
    snap.data['platformReviews'] = [
      {'platform': 'trendyol_go', 'reviewId': 'r1', 'createdAt': '2026-11-20T10:00:00Z',
        'rating': {'average': 50, 'flavor': 50}, 'comment': 'Çok lezzetli', 'products': ['Falafel']},
      {'platform': 'trendyol_go', 'reviewId': 'r2', 'createdAt': '2026-11-21T10:00:00Z',
        'rating': {'average': 20}, 'reply': {'text': 'Teşekkürler', 'status': 'APPROVED'}},
    ];
    store.replace(snap.data, snap.revision);
    final server = PosLanServer(store, port: 0, staffHtml: '<p>', yoneticiHtml: '<p>', authGate: LanAuthGate(auth));
    await server.start();
    addTearDown(() async { await server.stop(); server.dispose(); });
    Future<(int, Map)> call(String path, String cookie) async {
      final c = HttpClient();
      try {
        final r = await c.openUrl('GET', Uri.parse('http://127.0.0.1:${server.port}$path'));
        r.headers.set(HttpHeaders.cookieHeader, cookie);
        final res = await r.close();
        return (res.statusCode, jsonDecode(await res.transform(utf8.decoder).join()) as Map);
      } finally { c.close(force: true); }
    }
    Future<String> login(String u, String p) async {
      final c = HttpClient();
      try {
        final r = await c.openUrl('POST', Uri.parse('http://127.0.0.1:${server.port}/api/auth/login'));
        r.headers.contentType = ContentType.json;
        r.write(jsonEncode({'username': u, 'password': p, 'deviceId': 'device-$u-000000', 'client': 'personel'}));
        final res = await r.close();
        await res.drain<void>();
        return res.headers.value(HttpHeaders.setCookieHeader)!.split(';').first;
      } finally { c.close(force: true); }
    }
    auth.setSetting('lan_login_required', '0');
    final staff = await login('ayse', 'staff-pass-1');
    expect((await call('/api/work/reviews', staff)).$1, 200, reason: 'owner 2026-12-22: Personel reads them too');
    expect((await call('/api/work/google', staff)).$1, 403);
    final mudur = await login('mudur', 'mudur-pass-1');
    final (rs, rb) = await call('/api/work/reviews', mudur);
    expect(rs, 200, reason: '$rb');
    expect(rb['total'], 2);
    expect((rb['reviews'] as List).first['reviewId'], 'r2', reason: 'newest first');
    expect(((rb['reviews'] as List).last as Map).containsKey('customerName'), false, reason: 'no customer identity');
    // Google is not linked on this PC: an honest "not connected", never fake data.
    final (gs, gb) = await call('/api/work/google', mudur);
    expect(gs, 200);
    expect(gb['connected'], false);
  });
}
