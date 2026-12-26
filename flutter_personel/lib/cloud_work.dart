/// Mesai, Vardiya and Performansım in the cloud app (owner 2026-12-20).
///
/// The screens were written for the restaurant Wi-Fi `/api/work/*` replies.
/// In the cloud app there is no Windows address, so those calls reached the
/// website and got its HTML page ("JSON Parse error: Unrecognized token '<'").
/// Here the same replies are built from the cloud reads
/// (`nohut_workforce_own_week`, `nohut_personal_performance_view`) and every
/// write goes to the Nohut POS as a queued command. The Nohut POS still checks and saves every record.
library;

import 'cloud_link.dart';
import 'offline.dart' show OutItem, heldText, istanbulToday;
import 'team_week.dart' show loadTeamWeek;
import 'trendyol_live.dart' show cloudPlatformReviews;
import 'work_overlay.dart' show clashIn, overlapIn, overlayPay, overlayWork;

typedef Json = Map<String, dynamic>;

/// Istanbul is UTC+3 all year.
DateTime _ist(DateTime t) => t.toUtc().add(const Duration(hours: 3));
String _day(DateTime t) {
  final i = _ist(t);
  return '${i.year.toString().padLeft(4, '0')}-${i.month.toString().padLeft(2, '0')}-${i.day.toString().padLeft(2, '0')}';
}
String _hm(DateTime t) {
  final i = _ist(t);
  return '${i.hour.toString().padLeft(2, '0')}:${i.minute.toString().padLeft(2, '0')}';
}

int _int(Object? v) => v is num ? v.toInt() : 0;

/// The cloud own-week reply in the LAN `/api/work/week` shape.
Json cloudWeekToLan(Json r, {String? employeeName, Json? money}) {
  final w = r['week'] is Map ? Map<String, dynamic>.from(r['week'] as Map) : <String, dynamic>{};
  final emp = r['employee'] is Map ? Map<String, dynamic>.from(r['employee'] as Map) : <String, dynamic>{};
  final status = w['status'] is Map ? Map<String, dynamic>.from(w['status'] as Map) : <String, dynamic>{};
  final pay = w['pay'] is Map ? Map<String, dynamic>.from(w['pay'] as Map) : null;
  final name = '${emp['name'] ?? employeeName ?? ''}';

  final plans = <Json>[
    for (final p in (w['plans'] is List ? w['plans'] as List : const []))
      if (p is Map) {...Map<String, dynamic>.from(p), 'mine': true, 'employeeName': name},
  ];
  final work = <Json>[];
  for (final x in (w['work'] is List ? w['work'] as List : const [])) {
    if (x is! Map) continue;
    final start = DateTime.tryParse('${x['start']}');
    if (start == null) continue;
    final end = x['end'] == null ? null : DateTime.tryParse('${x['end']}');
    final brk = _int(x['breakMinutes']);
    final span = end == null ? DateTime.now().difference(start).inMinutes : end.difference(start).inMinutes;
    final voided = x['voided'] == true;
    work.add({
      'id': x['id'], 'updatedAt': x['updatedAt'], 'start': x['start'], 'end': x['end'],
      'source': x['source'], 'breakMinutes': brk, 'note': x['note'], 'voided': voided,
      'corrections': const [],
      'date': _day(start), 'from': _hm(start), 'to': end == null ? null : _hm(end),
      'minutes': span - brk < 0 ? 0 : span - brk,
      // An open record (only Başlangıç) can be edited to add its Bitiş.
      'editable': x['source'] == 'manual' && !voided,
      if (end == null && !voided) 'open': true,
      if (x['waiting'] == true) 'waiting': true,
      if (x['local'] == true) 'local': true,
      if (x['live'] == true) 'live': true,
    });
  }
  final submission = '${status['submission'] ?? 'Taslak'}';
  // Owner 2026-12-21: the server's weekly summary can lag behind the rows
  // (it was only sent with the first sync), so hours come from the rows
  // themselves: the same start → end minus break the POS pays from.
  final closed = work.where((x) => x['voided'] != true && x['open'] != true)
      .fold<int>(0, (a, x) => a + (x['minutes'] as int));
  final (livePay, payments) = overlayPay(pay, money, '${w['weekStart']}',
    minutes: work.any((x) => x['waiting'] == true || x['live'] == true) ? closed - _int(status['workedMinutes']) : 0);
  final days = {for (final x in work) if (x['voided'] != true) x['date']}.length;
  return {
    'today': r['today'],
    'self': true,
    'week': {
      'weekStart': w['weekStart'],
      'employee': {'id': emp['id'], 'name': name,
        'payType': pay?['payType'], 'payRateCents': pay?['rateCents']},
      'status': {
        'status': work.isEmpty && submission == 'Taslak' ? 'Çalışma yok' : submission,
        'submittedAt': status['submittedAt'],
        'closedMinutes': closed,
        // Closed records plus an open one running until now.
        'minutes': closed + work
            .where((x) => x['open'] == true).fold<int>(0, (a, x) => a + (x['minutes'] as int)),
        'daysWorked': days,
      },
      'plans': plans,
      'plannedMinutes': _int(status['plannedMinutes']),
      'work': work,
      if (livePay != null) 'pay': {...livePay, 'minutes': closed},
      'payments': payments,
      if (w['failed'] is List) 'failed': w['failed'],
    },
  };
}

/// Only the fields the cloud queue (and the Nohut POS route) accept.
/// Owner 2026-12-20 ("full from cloud"): every Mesai/Vardiya write.
Json? cloudWorkCommand(Json body) {
  final action = '${body['action'] ?? ''}';
  String s(Object? v) => v == null ? '' : '$v';
  Json version() => {'id': '${body['id']}', 'expectedUpdatedAt': s(body['expectedUpdatedAt'])};
  switch (action) {
    case 'work_save':
    case 'plan_save':
      final plan = action == 'plan_save';
      return {
        'action': action,
        'date': s(body['date']),
        'start': s(body['start']),
        'end': s(body['end']),
        if ('${body['note'] ?? ''}'.isNotEmpty) 'note': '${body['note']}',
        if (body['id'] != null) ...version(),
        if (plan) 'dayOff': body['dayOff'] == true,
        if (plan && body['repeatWeeks'] is int) 'repeatWeeks': body['repeatWeeks'],
        if (plan && body['confirmOverlap'] == true) 'confirmOverlap': true,
      };
    case 'work_void':
      return {'action': action, ...version(), 'reason': s(body['reason'])};
    case 'plan_cancel':
      return {'action': action, ...version()};
    case 'plan_copy_week':
      return {'action': action, 'fromWeekStart': s(body['fromWeekStart']), 'toWeekStart': s(body['toWeekStart'])};
    case 'week_submit':
      return {'action': action, 'weekStart': s(body['weekStart']), if (body['noWork'] == true) 'noWork': true};
  }
  return null;
}

/// The week from the server; without internet its copy, and an empty week when
/// this one was never read (a new Monday), so Giriş still has its place.
Future<Json> _readWeek(CloudLink cloud, String? weekStart) async {
  Future<Json> ask(String? w) => cloud.read('nohut_workforce_own_week', {'p_week_start': w});
  Json? r;
  try {
    r = await ask(weekStart);
  } catch (_) {
    if (!cloud.offline.value) rethrow;
  }
  if (!cloud.offline.value) return r!;
  final want = weekStart ?? _mondayOf(istanbulToday());
  bool fits(Json? x) => x != null && (x['week'] is! Map || (x['week'] as Map)['weekStart'] == want);
  if (fits(r)) return r!;
  Json? other;
  for (final w in [if (weekStart == null) want else null, _mondayOf(istanbulToday())]) {
    try {
      final x = await ask(w);
      if (fits(x)) return x;
      other ??= x;
    } catch (_) {}
  }
  final known = r ?? other;
  if (known == null) throw const FormatException('Bu hafta bu telefonda henüz yok. İnternet gelince açılır.');
  return {'status': 'ok', 'today': istanbulToday(), 'employee': known['employee'],
    'week': {'weekStart': want, 'plans': const [], 'work': const [], 'status': const {'submission': 'Taslak'}}};
}

/// The own week with the writes Nohut POS has not taken yet.
Future<Json> _ownWeek(CloudLink cloud, String? weekStart) async {
  final reads = await Future.wait<Json?>([
    _readWeek(cloud, weekStart),
    // Optional: a missing answer only hides what still waits.
    cloud.read('nohut_work_writes', const {}).then<Json?>((v) => v, onError: (_) => null),
  ]);
  final r = reads[0]!;
  final items = reads[1]?['items'];
  if (r['week'] is! Map || items is! List || items.isEmpty) return r;
  final writes = [for (final x in items) if (x is Map) Map<String, dynamic>.from(x)];
  final week = Map<String, dynamic>.from(r['week'] as Map);
  var previous = <Json>[];
  for (final w in writes) {
    final p = w['payload'];
    if (p is Map && p['action'] == 'plan_copy_week' && p['toWeekStart'] == week['weekStart'] && w['state'] != 'confirmed') {
      final old = await cloud.read('nohut_workforce_own_week', {'p_week_start': p['fromWeekStart']});
      final raw = old['week'] is Map ? overlayWork(Map<String, dynamic>.from(old['week'] as Map), writes) : const <String, dynamic>{};
      previous = [for (final x in (raw['plans'] as List? ?? const [])) if (x is Map) Map<String, dynamic>.from(x)];
    }
  }
  return {...r, 'week': overlayWork(week, writes, previous: previous)};
}

String _mondayOf(String day) {
  final d = DateTime.parse('${day}T00:00:00Z');
  return d.subtract(Duration(days: d.weekday - 1)).toIso8601String().substring(0, 10);
}

/// `/api/work/*` answered from the cloud. Same (status, body) contract.
Future<(int, Json)> cloudWork(CloudLink cloud, String method, String path,
    {Map<String, String>? query, Json? body}) async {
  Json? note(Json r) {
    if (r['status'] == 'forbidden') return {'message': 'Bu bölüm için yetkiniz yok.'};
    return null;
  }
  switch ((method, path)) {
    case ('GET', 'week'):
    case ('GET', 'schedule'):
      final ws = query?['weekStart'];
      final both = await Future.wait<Json?>([_ownWeek(cloud, (ws == null || ws.isEmpty) ? null : ws),
        // Optional: without it the salary shows what Nohut POS last sent.
        if (path == 'week') cloud.read('nohut_staff_money_view', const {}).then<Json?>((v) => v, onError: (_) => null)]);
      final r = both.first!;
      final bad = note(r);
      if (bad != null) return (403, bad);
      final lan = cloudWeekToLan(r, employeeName: cloud.info?.username, money: both.length > 1 ? both[1] : null);
      if (path == 'week') return (200, lan);
      final week = lan['week'] as Json;
      // Everybody's plans (owner 2026-12-23); without them one's own.
      try {
        final team = await loadTeamWeek(cloud, '${week['weekStart']}');
        return (200, {'weekStart': week['weekStart'], 'today': lan['today'], 'plans': [
          for (final (i, p) in team.people.indexed) for (final x in p.plans) {...x, 'employeeName': p.name, 'mine': p.me, 'colour': i}]});
      } catch (_) {
        return (200, {'weekStart': week['weekStart'], 'today': lan['today'], 'plans': week['plans']});
      }
    // Owner 2026-12-22: Personel reads the Trendyol Go feedback too.
    case ('GET', 'reviews'):
      return (200, await cloudPlatformReviews(cloud));
    case ('GET', 'performance'):
      final r = await cloud.read('nohut_personal_performance_view', {'p_range': query?['range'] ?? 'day'});
      final bad = note(r);
      if (bad != null) return (403, bad);
      if (r['performance'] is! Map) {
        return (200, {'message': 'Henüz performans verisi yok. Nohut POS eşitledikten sonra görünür.'});
      }
      final perf = Map<String, dynamic>.from(r['performance'] as Map);
      // The view's hours come from the last weekly summary, which leaves out a
      // shift still running. Count today / this week from the live Mesai rows
      // instead (owner 2026-12-21: Performansım showed 0 sa while working).
      final range = query?['range'] ?? 'day';
      if (range == 'day' || range == 'week') {
        try {
          final w = await _ownWeek(cloud, null);
          if (w['status'] == null || w['status'] == 'ok') {
            final lan = cloudWeekToLan(w, employeeName: cloud.info?.username);
            final week = lan['week'] as Json;
            final today = '${lan['today'] ?? ''}';
            final work = [for (final x in (week['work'] as List? ?? const [])) if (x is Map && x['voided'] != true) x];
            final live = range == 'week'
                ? ((week['status'] as Map?)?['minutes'] as int? ?? 0)
                : work.where((x) => x['date'] == today).fold<int>(0, (a, x) => a + ((x['minutes'] as int?) ?? 0));
            if (live > ((perf['workedMinutes'] as num?)?.toInt() ?? 0)) perf['workedMinutes'] = live;
          }
        } catch (_) {}
      }
      return (200, {'performance': perf});
    case ('POST', 'write'):
      final b = body ?? const {};
      final command = cloudWorkCommand(b);
      if (command == null) {
        return (422, {'error': 'invalid_request', 'message': 'Geçersiz işlem.'});
      }
      final id = '${b['requestId'] ?? ''}';
      if (id.isEmpty) return (422, {'error': 'invalid_request', 'message': 'İstek kimliği eksik.'});
      // Say an overlap now: Nohut POS may only answer tomorrow.
      if (command['date'] is String && command['confirmOverlap'] != true) {
        String? clash;
        Json? existing;
        try {
          final r = await _ownWeek(cloud, _mondayOf('${command['date']}'));
          if (r['week'] is Map) {
            final week = Map<String, dynamic>.from(r['week'] as Map);
            clash = overlapIn(week, command);
            existing = clashIn(week, command);
          }
        } catch (_) {/* Nohut POS still checks */}
        if (clash != null) {
          return command['action'] == 'plan_save'
              ? (409, {'error': 'overlap', 'message': clash}) : (422, {'error': 'overlap_work', 'message': '$clash.',
                  if (existing?['source'] == 'manual') 'existing': existing});
        }
      }
      final rid = cloud.requestIdFor('work:$id');
      // APK: kept on the phone first, so it is not lost without internet.
      final ({bool held, String? id})? posted;
      try {
        posted = await cloud.post(OutItem.command, command['action'] as String, command, rid);
      } on FormatException catch (e) {
        return (422, {'error': 'rejected', 'message': e.message});
      }
      if (posted != null && posted.id == null) return (200, {'ok': true});
      if (posted?.held == true) return (200, {'ok': true, 'queued': true, 'held': true, 'message': heldText});
      final queued = posted != null ? {'requestId': posted.id}
          : await cloud.enqueue(command['action'] as String, {...command, 'requestId': rid});
      // Owner 2026-12-21: a refusal must show, not vanish.
      final (state, why) = await cloud.waitCommand('${queued['requestId']}', attempts: 4);
      if (state == 'rejected') {
        return (422, {'error': 'rejected', 'message': 'Nohut POS kaydetmedi: ${why ?? 'işlem reddedildi.'}'});
      }
      if (state == 'confirmed') return (200, {'ok': true});
      return (200, {'ok': true, 'queued': true,
        'message': 'Kaydınız alındı. Nohut POS kapalıysa, açılınca kendiliğinden yazılır.'});
    default:
      return (404, {'message': 'Bu bölüm bulutta henüz yok.'});
  }
}

