/// Mesai / Vardiya the person wrote that the cloud week does not show yet
/// (owner 2026-12-22: "write it without the POS open"). The writes wait in
/// the cloud until Nohut POS is on; the phone already lists them, with the
/// same record id and version Nohut POS will give them, so a waiting record
/// can be corrected or closed too.
library;

typedef Json = Map<String, dynamic>;

const _failedStates = {'rejected', 'conflict', 'expired', 'reconciliation_required'};

String _addDays(String day, int n) =>
    DateTime.parse('${day}T00:00:00Z').add(Duration(days: n)).toIso8601String().substring(0, 10);

/// ISO instant of an Istanbul wall time (UTC+3 all year).
String _at(String day, String hm) => DateTime.parse('${day}T$hm:00+03:00').toUtc().toIso8601String();

DateTime? _time(Object? v) => DateTime.tryParse('${v ?? ''}');

/// [week] is the raw `nohut_workforce_own_week` week; [writes] the items of
/// `nohut_work_writes`, oldest first; [previous] last week's plans (only
/// needed for a waiting "Geçen haftayı kopyala"). Returns a new week.
Json overlayWork(Json week, List<Json> writes, {List<Json> previous = const []}) {
  final from = '${week['weekStart']}';
  if (writes.isEmpty || _time(from) == null) return week;
  final to = _addDays(from, 6);
  bool here(String day) => day.compareTo(from) >= 0 && day.compareTo(to) <= 0;
  List<Json> list(Object? v) => [for (final x in (v is List ? v : const [])) if (x is Map) Map<String, dynamic>.from(x)];
  final work = list(week['work']), plans = list(week['plans']);
  final status = week['status'] is Map ? Map<String, dynamic>.from(week['status'] as Map) : <String, dynamic>{};
  final failed = <Json>[];
  var plansChanged = false;

  for (final w in writes) {
    final p = w['payload'] is Map ? Map<String, dynamic>.from(w['payload'] as Map) : <String, dynamic>{};
    final state = '${w['state']}', action = '${p['action']}', id = p['id'];
    final day = '${p['date'] ?? ''}', issued = _time(w['issuedAt']);
    if (issued == null) continue;
    if (_failedStates.contains(state)) {
      failed.add({'action': action, 'id': id, 'date': day, 'start': p['start'], 'end': p['end'],
        'state': state, 'message': w['message'], 'issuedAt': w['issuedAt']});
      continue;
    }
    final mark = {'updatedAt': w['issuedAt'], if (state != 'confirmed') 'waiting': true,
      // Not sent yet: no internet.
      if (w['local'] == true) 'local': true,
      // Counted here, whatever the last weekly summary says.
      'live': true};
    // Already in the cloud copy: nothing to add.
    bool newer(Json row) => _time(row['updatedAt'])?.isBefore(issued) ?? true;

    switch (action) {
      case 'work_save':
        final start = '${p['start']}', end = '${p['end'] ?? ''}';
        final values = {
          'start': _at(day, start),
          'end': end.isEmpty ? null : _at(end.compareTo(start) <= 0 ? _addDays(day, 1) : day, end),
          'note': p['note'], ...mark,
        };
        if (id == null) {
          final own = 'mw_${w['requestId']}';
          if (here(day) && !work.any((x) => x['id'] == own)) {
            work.add({'id': own, 'source': 'manual', 'breakMinutes': 0, 'voided': false, ...values});
          }
        } else {
          for (final x in work.where((x) => x['id'] == id && newer(x))) { x.addAll(values); }
          work.removeWhere((x) => x['id'] == id && !here(_istanbulDay('${x['start']}')));
        }
      case 'work_void':
        work.removeWhere((x) => x['id'] == id);
      case 'plan_save':
        final off = p['dayOff'] == true, start = '${p['start']}', end = '${p['end']}';
        final values = {
          'start': off ? '00:00' : start, 'end': off ? '00:00' : end,
          'endsNextDay': !off && end.compareTo(start) <= 0, 'dayOff': off, 'note': p['note'], ...mark,
        };
        plansChanged = true;
        if (id == null) {
          final repeat = p['repeatWeeks'] is int ? p['repeatWeeks'] as int : 0;
          for (var n = 0; n <= repeat; n++) {
            final date = _addDays(day, 7 * n), own = 'vp_${w['requestId']}_$n';
            if (here(date) && !plans.any((x) => x['id'] == own)) {
              plans.add({'id': own, 'date': date, 'breakMinutes': 0, 'cancelled': false, ...values});
            }
          }
        } else {
          for (final x in plans.where((x) => x['id'] == id && newer(x))) { x.addAll({...values, 'date': day}); }
          plans.removeWhere((x) => x['id'] == id && !here('${x['date']}'));
        }
      case 'plan_cancel':
        plansChanged = true;
        plans.removeWhere((x) => x['id'] == id);
      case 'plan_copy_week' when p['toWeekStart'] == from && state != 'confirmed':
        final days = DateTime.parse(from).difference(DateTime.parse('${p['fromWeekStart']}')).inDays;
        for (final x in previous) {
          final date = _addDays('${x['date']}', days);
          if (!here(date) || plans.any((y) => y['date'] == date)) continue;
          plansChanged = true;
          // Its id is only known once Nohut POS copies it: not editable yet.
          plans.add({...x, ...mark, 'id': 'copy_$date', 'date': date, 'locked': true});
        }
      case 'week_submit' when p['weekStart'] == from && state != 'confirmed':
        status..['submission'] = p['noWork'] == true ? 'Çalışma yok' : 'Gönderildi'..['submittedAt'] = w['issuedAt'];
    }
  }
  work.sort((a, b) => _time(a['start'])!.compareTo(_time(b['start'])!));
  plans.sort((a, b) => '${a['date']} ${a['start']}'.compareTo('${b['date']} ${b['start']}'));
  failed.removeWhere((f) => _settled(f, work, here));
  if (plansChanged) status['plannedMinutes'] = plans.fold<int>(0, (n, p) => n + _planMinutes(p));
  return {...week, 'work': work, 'plans': plans, 'status': status, 'failed': failed};
}

/// The salary of [week] as of now (owner 2026-12-23): what the person wrote
/// counts at once, also while Nohut POS is off, and every payment is listed.
/// [money] is `nohut_staff_money_view`; [minutes] = hours the summary of the
/// POS does not have yet. Returns the pay and the payments of the week.
(Json?, List<Json>) overlayPay(Json? pay, Json? money, String week, {int minutes = 0}) {
  List<Json> of(String key) => [for (final x in (money?[key] is List ? money![key] as List : const []))
    if (x is Map && x['weekStart'] == week) Map<String, dynamic>.from(x)];
  int cents(Json p) => p['amountCents'] is int ? p['amountCents'] as int : 0;
  final waiting = [for (final p in of('received')) if (const {'pending', 'processing', 'confirmed'}.contains(p['state'])) p];
  final replaced = {for (final p in waiting) if (p['replaces'] != null) '${p['replaces']}'};
  final saved = of('payments');
  final list = [
    for (final p in waiting) if (p['void'] != true) {...p, 'waiting': true},
    for (final p in saved) if (!replaced.contains('${p['requestId']}')) p,
  ]..sort((a, b) => '${b['paidOn']}'.compareTo('${a['paidOn']}'));
  if (pay == null) return (null, list);
  final rate = pay['rateCents'], known = pay['earnedCents'];
  final earned = known is int && minutes != 0 && pay['payType'] == 'Saatlik' && rate is int && pay['rateComplete'] != false
      ? known + (minutes * rate / 60).round() : known;
  final change = list.fold<int>(0, (n, p) => n + cents(p)) - saved.fold<int>(0, (n, p) => n + cents(p));
  if (change == 0 && earned == known) return (pay, list);
  final paid = (pay['paidCents'] is int ? pay['paidCents'] as int : 0) + change;
  return ({...pay, 'earnedCents': earned, 'paidCents': paid,
    if (change != 0 && list.isNotEmpty) 'lastPaidOn': list.first['paidOn'],
    if (earned is int) ...{
      'remainingCents': earned > paid ? earned - paid : 0,
      'overpaidCents': paid > earned ? paid - earned : 0,
      'financialStatus': paid <= 0 ? 'Ödenmedi' : paid >= earned ? 'Ödendi' : 'Kısmen Ödendi',
      if (paid >= earned) 'overdue': false,
    }}, list);
}

/// A refused Mesai whose hours are recorded after all is no longer news
/// (owner 2026-12-22: old red cards stayed although the hours were saved).
/// One refused for an overlap belongs to its own week only, next to the
/// record it met; there it names that record so it can be corrected.
bool _settled(Json f, List<Json> work, bool Function(String day) here) {
  if (f['action'] != 'work_save') return false;
  final day = '${f['date']}', overlap = '${f['message'] ?? ''}'.contains('başka mesai');
  if (!here(day)) return overlap;
  final hit = clashIn({'work': work}, f);
  if (hit == null) return false;
  final end = '${f['end'] ?? ''}';
  if (hit['from'] == f['start'] && (hit['to'] ?? '') == end) return true;
  if (overlap) f['existing'] = hit;
  return false;
}

String _istanbulDay(String iso) =>
    (_time(iso) ?? DateTime.utc(1970)).toUtc().add(const Duration(hours: 3)).toIso8601String().substring(0, 10);

int _planMinutes(Json p) {
  if (p['dayOff'] == true || p['cancelled'] == true) return 0;
  final (a, b) = planSpan(p);
  final m = b.difference(a).inMinutes - ((p['breakMinutes'] as num?)?.toInt() ?? 0);
  return m < 0 ? 0 : m;
}

(DateTime, DateTime) planSpan(Json p) {
  final day = '${p['date']}';
  return (DateTime.parse(_at(day, '${p['start']}')),
      DateTime.parse(_at(p['endsNextDay'] == true ? _addDays(day, 1) : day, '${p['end']}')));
}

/// What Nohut POS would refuse later, said now: another record of the same
/// person at the same time. [week] is the overlaid raw week.
String? overlapIn(Json week, Json command, {DateTime? now}) {
  final x = clashIn(week, command, now: now);
  if (x == null) return null;
  return command['action'] == 'plan_save' ? '${command['date']} tarihinde başka vardiyanız var'
      : 'Bu saatlerde başka mesai kaydınız var: ${x['from']}–${x['to'] ?? 'devam ediyor'}';
}

String _wall(String iso) => _time(iso)!.toUtc().add(const Duration(hours: 3)).toIso8601String().substring(11, 16);

/// The record in the way, with its wall-clock `date`, `from` and `to`.
Json? clashIn(Json week, Json command, {DateTime? now}) {
  if (!const {'work_save', 'plan_save'}.contains(command['action']) || command['dayOff'] == true) return null;
  final start = '${command['start']}', end = '${command['end'] ?? ''}', day = '${command['date']}';
  final clock = (now ?? DateTime.now()).toUtc();
  final a = DateTime.parse(_at(day, start));
  final b = end.isEmpty ? clock : DateTime.parse(_at(end.compareTo(start) <= 0 ? _addDays(day, 1) : day, end));
  final plan = command['action'] == 'plan_save';
  for (final x in (week[plan ? 'plans' : 'work'] as List? ?? const []).whereType<Map>()) {
    if (x['id'] == command['id'] || x['voided'] == true || x['cancelled'] == true || x['dayOff'] == true) continue;
    final (c, d) = plan ? planSpan(Map<String, dynamic>.from(x))
        : (_time(x['start'])!.toUtc(), x['end'] == null ? clock : _time(x['end'])!.toUtc());
    if (a.isBefore(d) && c.isBefore(b)) {
      return plan ? Map<String, dynamic>.from(x) : {...x, 'date': _istanbulDay('${x['start']}'),
        'from': _wall('${x['start']}'), 'to': x['end'] == null ? null : _wall('${x['end']}')};
    }
  }
  return null;
}
