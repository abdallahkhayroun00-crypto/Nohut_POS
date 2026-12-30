// Owner 2026-12-20: in the cloud app Vardiya, Performansım and the Ana Sayfa
// week showed "JSON Parse error: Unrecognized token '<'" because they called
// the restaurant Wi-Fi address. They now read the cloud. Synthetic data only.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/cloud_session.dart';
import 'package:nohut_personel/cloud_work.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/requests_page.dart';
import 'package:nohut_personel/style.dart';


class _Mem implements SessionStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async => value == null ? m.remove(key) : m[key] = value;
}

final calls = <String, Map<String, dynamic>>{};
final enqueued = <Map<String, dynamic>>[];
var commandState = 'pending';
List<Map<String, dynamic>>? workWrites;
var pending = <Map<String, dynamic>>[
  {'requestId': '11111111-1111-4111-8111-111111111111', 'username': 'selma', 'client': 'personel',
   'role': 'Personel', 'label': 'Android', 'requestedAt': '2026-12-20T08:00:00Z'},
];

const week = {
  'today': '2026-12-20',
  'employee': {'id': 3, 'name': 'Deneme Personel', 'active': true},
  'week': {
    'weekStart': '2026-12-14', 'weekEnd': '2026-12-20',
    'plans': [{'id': 'p1', 'updatedAt': '2026-12-13T10:00:00Z', 'date': '2026-12-15', 'start': '10:00', 'end': '18:00',
      'endsNextDay': false, 'dayOff': false, 'breakMinutes': 0, 'note': null, 'cancelled': false}],
    'work': [
      {'id': 's1', 'updatedAt': '2026-12-15T19:00:00Z', 'start': '2026-12-15T07:00:00Z', 'end': '2026-12-15T15:30:00Z',
       'source': 'manual', 'breakMinutes': 0, 'note': 'öğle', 'voided': false},
      {'id': 's2', 'updatedAt': '2026-12-20T08:00:00Z', 'start': '2026-12-20T07:00:00Z', 'end': null,
       'source': 'manual', 'breakMinutes': 0, 'note': null, 'voided': false},
    ],
    'status': {'submission': 'Taslak', 'submittedAt': null, 'workedMinutes': 510, 'plannedMinutes': 480},
    'pay': {'payrollEligible': true, 'payType': 'Saatlik', 'rateCents': 15000, 'earnedCents': 127500,
      'paidCents': 0, 'remainingCents': 127500, 'financialStatus': 'Ödenmedi', 'overdue': false, 'lastPaidOn': null},
  },
};

http.Response _j(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json; charset=utf-8'});

CloudLink link() => CloudLink(
  config: CloudConfig(base: Uri.parse('https://nohut-personel.pages.dev'),
      supabase: Uri.parse('https://abc.supabase.co'), publishableKey: 'sb_publishable_${'x' * 24}'),
  client: 'personel', store: _Mem(),
  http: MockClient((r) async {
    final name = r.url.pathSegments.last;
    if (r.body.isNotEmpty) calls[name] = Map<String, dynamic>.from(jsonDecode(r.body) as Map);
    switch (name) {
      case 'login':
        return _j({'accessToken': 'jwt', 'session': {
          'status': 'ok', 'username': 'deneme', 'role': 'Yönetici', 'is_owner': false, 'employee_id': 3,
          'has_pin': true, 'grants': ['shifts.self', 'staff.manage'], 'permission_version': 4}});
      case 'nohut_work_writes':
        return workWrites == null ? _j({'error': 'unavailable'}, 503) : _j({'status': 'ok', 'items': workWrites});
      case 'nohut_workforce_own_week':
        return _j(week);
      case 'nohut_personal_performance_view':
        return _j({'status': 'ok', 'performance': {'range': 'day', 'orders': 7, 'salesCents': 98000}});
      case 'nohut_enqueue_command':
        enqueued.add(Map<String, dynamic>.from(jsonDecode(r.body) as Map));
        return _j({'status': 'accepted', 'request_id': (jsonDecode(r.body) as Map)['p_request_id']});
      case 'nohut_command_status':
        final id = (jsonDecode(r.body) as Map)['p_request_id'];
        return _j({'request_id': id, 'state': commandState,
          if (commandState == 'rejected') 'result': {'message': 'Bu saatlerde başka mesai kaydınız var'}});
      case 'nohut_link_requests':
        return _j({'status': 'ok', 'requests': pending});
      case 'nohut_decide_link':
        pending = [];
        return _j({'status': 'approved'});
    }
    return http.Response('<!doctype html>', 404);
  }));

Future<NohutApi> signedIn() async {
  FlutterSecureStorage.setMockInitialValues({});
  final api = NohutApi();
  final l = link();
  await api.enableCloud('personel', link: l);
  await l.login('deneme', '47302');
  l.pollEvery = Duration.zero;
  commandState = 'pending';
  workWrites = null;
  return api;
}

void main() {
  test('duty read requires queue; pending close ends timer without a second shift', () async {
    final api = await signedIn();
    const query = {'requireQueue': 'true'};
    await expectLater(api.work('GET', 'week', query: query), throwsA(isA<FormatException>()));
    workWrites = [{'requestId': 'synthetic-close', 'state': 'processing', 'issuedAt': '2026-12-20T11:37:52Z',
      'payload': {'action': 'work_save', 'id': 's2', 'date': '2026-12-20', 'start': '10:00', 'end': '14:37'}}];
    final (st, b) = await api.work('GET', 'week', query: query);
    expect(st, 200);
    final work = ((b['week'] as Map)['work'] as List).cast<Map>();
    expect(work, hasLength(2));
    expect(work.where((r) => r['open'] == true), isEmpty);
    expect(work.last['to'], '14:37');
    expect(work.last['waiting'], true);
    workWrites = null;
    await expectLater(api.work('GET', 'week', query: query), throwsA(isA<FormatException>()));
  });
  test('week, schedule and performance come from the cloud in the screens\' shape', () async {
    final api = await signedIn();
    expect(api.cloudMode, true);
    final (st, b) = await api.work('GET', 'week', query: {'weekStart': '2026-12-14'});
    expect(st, 200);
    expect(calls['nohut_workforce_own_week']!['p_week_start'], '2026-12-14');
    expect(calls['nohut_workforce_own_week']!['p_permission_version'], 4);
    final w = b['week'] as Map;
    expect(w['weekStart'], '2026-12-14');
    expect(w['plannedMinutes'], 480);
    final work = (w['work'] as List).cast<Map>();
    // Istanbul times (UTC+3). Owner 2026-12-21: an open record can be
    // edited (to add Bitiş) and its minutes count in the week total.
    expect(work.first['date'], '2026-12-15');
    expect(work.first['from'], '10:00');
    expect(work.first['to'], '18:30');
    expect(work.first['minutes'], 510);
    expect(work.first['editable'], true);
    expect(work.last['to'], isNull);
    expect(work.last['editable'], true);
    expect(work.last['open'], true);
    expect((w['status'] as Map)['minutes'],
        (w['status'] as Map)['closedMinutes'] + (work.last['minutes'] as int));
    expect((w['status'] as Map)['status'], 'Taslak');
    expect((w['status'] as Map)['daysWorked'], 2);
    expect((w['pay'] as Map)['remainingCents'], 127500);
    expect((w['employee'] as Map)['payRateCents'], 15000);

    final (st2, s) = await api.work('GET', 'schedule', query: {'weekStart': '2026-12-14'});
    expect(st2, 200);
    expect(((s['plans'] as List).single as Map)['mine'], true);

    final (st3, p) = await api.work('GET', 'performance', query: {'range': 'day'});
    expect(st3, 200);
    expect((p['performance'] as Map)['orders'], 7);
    expect(calls['nohut_personal_performance_view']!['p_range'], 'day');
    // Owner 2026-12-21: Bu Hafta counts the shift still running (s2, open).
    final (_, pw) = await api.work('GET', 'performance', query: {'range': 'week'});
    expect((pw['performance'] as Map)['workedMinutes'], (w['status'] as Map)['minutes']);
  });

  test('Mesai/Vardiya saves are queued for the Nohut POS with only the accepted fields', () async {
    final api = await signedIn();
    enqueued.clear();
    final (st, b) = await api.work('POST', 'write', body: {'requestId': 'abcdefghijklmnop1234', 'action': 'work_save',
      'date': '2026-12-20', 'start': '07:00', 'end': '09:00', 'breakMinutes': 0, 'note': ''});
    expect(st, 200);
    expect(b['queued'], true);
    final sent = enqueued.single;
    expect(sent['p_action'], 'work_save');
    final payload = sent['p_payload'] is String ? jsonDecode(sent['p_payload'] as String) : sent['p_payload'];
    expect(payload, {'action': 'work_save', 'date': '2026-12-20', 'start': '07:00', 'end': '09:00'});
    // The open Mesai of that day runs since 10:00: said now, nothing sent.
    final (clash, why) = await api.work('POST', 'write', body: {'requestId': 'abcdefghijklmnop1235', 'action': 'work_save',
      'date': '2026-12-20', 'start': '12:00', 'end': '13:00'});
    expect(clash, 422);
    expect(why['message'], contains('başka mesai'));
    expect(enqueued, hasLength(1));

    final (st2, b2) = await api.work('POST', 'write', body: {'requestId': 'abcdefghijklmnop5678', 'action': 'plan_save',
      'date': '2026-12-22', 'dayOff': false, 'start': '10:00', 'end': '18:00', 'breakMinutes': 0, 'note': 'x', 'repeatWeeks': 0});
    expect(st2, 200, reason: '$b2');
    expect(enqueued.last['p_action'], 'plan_save');

    // Owner 2026-12-20: delete, copy and send also go through the cloud.
    for (final (action, extra) in <(String, Map<String, Object>)>[
      ('work_void', {'id': 's1', 'expectedUpdatedAt': '2026-12-15T19:00:00Z', 'reason': 'yanlış'}),
      ('plan_cancel', {'id': 'p1', 'expectedUpdatedAt': '2026-12-13T10:00:00Z'}),
      ('plan_copy_week', {'fromWeekStart': '2026-12-07', 'toWeekStart': '2026-12-14'}),
      ('week_submit', {'weekStart': '2026-12-14'}),
    ]) {
      final (code, _) = await api.work('POST', 'write', body: {'requestId': 'req-$action-0000000000', 'action': action, ...extra});
      expect(code, 200, reason: action);
      expect(enqueued.last['p_action'], action);
      final sentPayload = enqueued.last['p_payload'] is String ? jsonDecode(enqueued.last['p_payload'] as String) : enqueued.last['p_payload'];
      expect(sentPayload, {'action': action, ...extra});
    }
  });

  test('a refusal by the Nohut POS is shown with its reason', () async {
    final api = await signedIn();
    commandState = 'rejected';
    final (st, b) = await api.work('POST', 'write', body: {'requestId': 'abcdefghijklmnop9999', 'action': 'work_save',
      'date': '2026-12-19', 'start': '11:32', 'end': '12:00'});
    expect(st, 422);
    expect(b['message'], contains('başka mesai kaydınız var'));
    commandState = 'confirmed';
    final (st2, b2) = await api.work('POST', 'write', body: {'requestId': 'abcdefghijklmnop9998', 'action': 'work_save',
      'date': '2026-12-19', 'start': '11:32', 'end': '12:00'});
    expect(st2, 200);
    expect(b2['queued'], isNull);
  });

  test('the cloud mapping keeps voided and open records honest', () {
    final lan = cloudWeekToLan({'week': {'weekStart': '2026-12-14', 'work': [], 'plans': [], 'status': {}}});
    expect(((lan['week'] as Map)['status'] as Map)['status'], 'Çalışma yok');
    expect(cloudWorkCommand({'action': 'delete_everything'}), isNull);
  });

  testWidgets('Ayarlar › Talepler lists a new device and approves it with the chosen role', (tester) async {
    final api = await signedIn();
    await tester.pumpWidget(MaterialApp(theme: NohutStyle.theme, home: RequestsPage(link: api.cloud!,
        payroll: (_) async => {'weekStart': '2026-12-14', 'rows': [
          {'employeeId': 3, 'employeeName': 'Deneme Personel', 'submissionStatus': 'Gönderildi',
           'submittedAt': '2026-12-20T06:00:00Z', 'workedMinutes': 510},
        ]})));
    await tester.pumpAndSettle();
    expect(find.text('selma'), findsOneWidget);
    expect(find.text('Deneme Personel'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('request-approve-11111111-1111-4111-8111-111111111111')));
    await tester.pumpAndSettle();
    expect(calls['nohut_decide_link']!['p_approve'], true);
    expect(calls['nohut_decide_link']!['p_role'], 'Personel');
    expect(find.textContaining('selma onaylandı'), findsOneWidget);
    expect(find.textContaining('Bekleyen cihaz isteği yok'), findsOneWidget);
  });
}

