/// Pushes the Windows-computed sales and team-performance projections that the
/// Personel/Yönetici apps read from the cloud. The numbers are produced by the
/// same functions as the LAN views and Windows Raporlar, so every client shows
/// the same figures. Only the primary PC runs this; credentials come from the
/// DPAPI agent vault; no payload carries credentials or customer contact data.
library;

import 'dart:async';

import 'demand_view.dart' show demandView;
import 'order_reporting.dart' show istanbulDay;
import 'personal_performance.dart';
import 'pos_logic.dart' show Json;
import 'sales_view.dart';

/// `(rpcName, payload)` → `ok` | `stale_ignored`; throws on refusal/outage.
typedef ProjectionSink = Future<String> Function(String method, Map<String, Object?> payload);

const salesProjectionRanges = ['week', 'last4', 'month'];
const performanceProjectionRanges = ['day', 'week', 'month'];

Map<String, Object?> salesPayload(Json state, String range, String today, int revision, DateTime now) {
  final v = salesView(state, range, today);
  final heat = demandView(state, range, today)['heatmap'];
  final online = (v['online'] as Map?) ?? const {};
  final onlineOrders = online['orders'] is int ? online['orders'] as int : 0;
  return {
    'range': v['range'], 'businessDay': today, 'from': v['from'], 'to': v['to'],
    'calculatedAt': now.toUtc().toIso8601String(), 'sourceRevision': revision,
    'daily': v['daily'], 'topProducts': v['topProducts'], 'heatmap': heat,
    'platforms': [
      if (onlineOrders > 0)
        {'source': 'Online platformlar', 'orders': onlineOrders, 'grossCents': online['grossCents'] ?? 0},
    ],
    'totals': v['totals'], 'note': v['note'],
  };
}

Map<String, Object?> performancePayload(Json state, String range, String today, int revision, DateTime now) {
  final t = teamPerformance(state, performanceRangeOf(range), today);
  return {
    'range': range, 'businessDay': today, 'from': t['from'], 'to': t['to'],
    'calculatedAt': now.toUtc().toIso8601String(), 'sourceRevision': revision,
    'people': t['people'], 'unassigned': t['unassigned'], 'totals': t['totals'], 'note': t['note'] ?? '',
  };
}

class ProjectionPushResult {
  const ProjectionPushResult(this.sent, this.failed, this.skipped);
  final int sent, failed, skipped;
}

class CloudProjectionReporter {
  CloudProjectionReporter({required this.state, required this.sink, DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  /// Current committed state and its revision (the monotonic source revision).
  final ({Json data, int revision}) Function() state;
  final ProjectionSink sink;
  final DateTime Function() _clock;
  final _pushed = <String, (int, String)>{};

  /// Sends every projection whose source changed since its last success (or
  /// whose business day rolled over). A failure never blocks the others and
  /// is retried on the next call; nothing is written locally.
  Future<ProjectionPushResult> push() async {
    final now = _clock();
    final today = istanbulDay(now);
    final s = state();
    if (s.revision <= 0) return const ProjectionPushResult(0, 0, 0);
    var sent = 0, failed = 0, skipped = 0;
    Future<void> one(String method, String range, Map<String, Object?> Function() build) async {
      final key = '$method:$range';
      final last = _pushed[key];
      if (last != null && last.$1 == s.revision && last.$2 == today) { skipped++; return; }
      try {
        await sink(method, build());
        _pushed[key] = (s.revision, today);
        sent++;
      } catch (_) {
        failed++;
      }
    }
    for (final r in salesProjectionRanges) {
      await one('nohut_agent_report_sales_analytics', r, () => salesPayload(s.data, r, today, s.revision, now));
    }
    for (final r in performanceProjectionRanges) {
      await one('nohut_agent_report_performance', r, () => performancePayload(s.data, r, today, s.revision, now));
    }
    return ProjectionPushResult(sent, failed, skipped);
  }
}
