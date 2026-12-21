/// QA-09 / O-03: Authoritative Windows-calculated weekly workforce & payroll
/// summaries for cloud projection (`workforceSummaries`).
///
/// Reuses Claude's authoritative `payrollStatus`, `ownWeek`, `payRateOn` and
/// `weekStartOf` functions — never recomputes wages independently in SQL.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'entity_storage.dart' show jsonEquals;
import 'finance_logic.dart' show financeRows;
import 'payroll.dart';
import 'pos_logic.dart';
import 'sync_outbox.dart' show OutboxChange;
import 'workforce.dart';

/// Collects every Monday weekStart that has any shift, plan, submission,
/// payroll payment, payroll review, or legacy payroll row, plus the current
/// and previous Istanbul week.
List<String> collectRelevantWeeks(Json state, {required String today}) {
  final cur = weekStartOf(today);
  final weeks = <String>{cur, addDays(cur, -7)};
  for (final shiftRow in asMaps(state['shifts'])) {
    final start = DateTime.tryParse('${shiftRow['start'] ?? ''}');
    if (start != null) weeks.add(weekStartOf(istanbulDayOfInstant(start)));
  }
  for (final p in asMaps(state['shiftPlans'])) {
    final day = '${p['date'] ?? ''}';
    if (isCalendarDay(day)) weeks.add(weekStartOf(day));
  }
  for (final tw in asMaps(state['timesheetWeeks'])) {
    final ws = '${tw['weekStart'] ?? ''}';
    if (isCalendarDay(ws)) weeks.add(weekStartOf(ws));
  }
  for (final key in ['payrollPayments', 'payrollReviews', 'weeklyPayroll']) {
    for (final row in financeRows(state, key)) {
      final ws = '${row['weekStart'] ?? ''}';
      if (isCalendarDay(ws)) weeks.add(weekStartOf(ws));
    }
  }
  return weeks.toList()..sort();
}

/// Builds the exact `workforceSummaries` cloud projection payload for
/// `nohut_private.apply_workforce_summary_projection`.
///
/// Missing wages stay `null` (never fabricated `0`); owner exclusion
/// (`payrollEligible: false`) and departed employees with unpaid work/payments
/// are preserved faithfully from `payrollStatus`.
Json serializeWorkforceSummaries(Json state, {DateTime? now, List<String>? weeks}) {
  final ts = (now ?? DateTime.now()).toUtc();
  final today = istanbulDayOfInstant(ts);
  final targetWeeks = weeks ?? collectRelevantWeeks(state, today: today);
  final rows = <Json>[];

  for (final e in asMaps(state['employees'])) {
    final id = e['id'];
    if (id is! int || id <= 0) continue;
    final name = '${e['name'] ?? ''}'.trim();
    if (name.isEmpty) continue;
    final active = e['active'] != false;
    final eligible = isPayrollEligible(e);

    for (final ws in targetWeeks) {
      final st = payrollStatus(state, id, ws, today: today);
      final ow = ownWeek(state, id, ws);
      final worked = st['minutes'] as int;
      final planned = ow['plannedMinutes'] as int;
      final paid = st['paidCents'] as int;
      final legacy = st['legacy'] == true;
      // Include active employees and any departed employee who has work, plans, or payments in this week.
      if (!active && worked == 0 && planned == 0 && paid == 0 && !legacy) continue;

      final rate = payRateOn(e, ws);
      rows.add({
        'employeeLocalId': id,
        'employeeName': name,
        'weekStart': ws,
        'weekEnd': st['weekEnd'],
        'dueDate': st['dueDate'],
        'payrollEligible': eligible,
        'workedMinutes': worked,
        'plannedMinutes': planned,
        'missingRateMinutes': st['missingRateMinutes'] as int,
        'rateComplete': st['rateComplete'] == true,
        'payType': rate?.$1,
        'rateKurus': rate?.$2,
        'earnedKurus': st['earnedCents'],
        'paidKurus': paid,
        'advanceKurus': st['advanceCents'] as int,
        'overpaidKurus': st['overpaidCents'] as int,
        'remainingKurus': st['remainingCents'],
        'financialStatus': st['financialStatus'],
        'reviewStatus': st['reviewStatus'],
        // Cloud vocabulary: Taslak / Gönderildi / Çalışmadı. A week edited
        // after sending is not up to date there, so it reads Taslak.
        'submissionStatus': switch (st['submission']) {
          'Gönderildi' => 'Gönderildi',
          'Çalışma yok' => 'Çalışmadı',
          _ => 'Taslak',
        },
        'submittedAt': st['submittedAt'],
        'overdue': st['overdue'] == true,
        'legacy': legacy,
        'lastPaidOn': st['lastPaidOn'],
      });
    }
  }

  return {
    'as_of_day': today,
    'calculated_at': ts.toIso8601String(),
    'rows': rows,
  };
}

/// State keys the weekly hours / payroll summary is computed from.
const workforceSummarySources = ['employees', 'shifts', 'shiftPlans', 'timesheetWeeks', 'finance'];

/// Owner 2026-12-21 ("saat and money not calculated" in the cloud app): the
/// summary was sent only with the first sync, so the cloud kept the 30/11
/// figures. Every committed change to Mesai, Vardiya, weekly submissions,
/// employees or payroll now also sends the recalculated summary (same
/// serializer as the first sync; the cloud keeps the newest revision).
List<OutboxChange> workforceSummaryChanges(Json previous, Json next, {DateTime? now}) {
  if (workforceSummarySources.every((k) => jsonEquals(previous[k], next[k]))) return const [];
  final at = now ?? DateTime.now();
  final after = serializeWorkforceSummaries(next, now: at);
  try {
    final before = serializeWorkforceSummaries(previous, now: at);
    if (jsonEquals(before['rows'], after['rows'])) return const [];
  } catch (_) {
    // An unreadable previous state only means "changed".
  }
  return [OutboxChange('workforceSummaries', 'core', 'upsert', after)];
}

/// sync_state key holding the hash of the last summary rows sent.
const workforceSummarySentKey = 'workforce_summary_sent_sha256';

String workforceSummaryHash(Json payload) =>
    sha256.convert(utf8.encode(jsonEncode(payload['rows']))).toString();

/// Like [workforceSummaryChanges], but also compares with the rows last
/// sent (owner 2026-12-21: after the update the cloud still had 30/11,
/// because nothing changed the rows since installing). The first write
/// after an install or upgrade sends the current summary once; afterwards
/// only real changes are sent. Returns the new hash to store when sent.
(List<OutboxChange>, String?) workforceSummaryOutbox(Json previous, Json next,
    {String? lastSent, DateTime? now, bool catchUp = true}) {
  final at = now ?? DateTime.now();
  if (lastSent == null && !catchUp) {
    final changes = workforceSummaryChanges(previous, next, now: at);
    return (changes, null);
  }
  if (lastSent != null &&
      workforceSummarySources.every((k) => jsonEquals(previous[k], next[k]))) {
    return (const [], null);
  }
  final after = serializeWorkforceSummaries(next, now: at);
  final hash = workforceSummaryHash(after);
  if (hash == lastSent) return (const [], null);
  return ([OutboxChange('workforceSummaries', 'core', 'upsert', after)], hash);
}
