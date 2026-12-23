/// Pushes the Windows-computed sales and team-performance projections that the
/// Personel/Yönetici apps read from the cloud. The numbers are produced by the
/// same functions as the LAN views and Windows Raporlar, so every client shows
/// the same figures. Only the primary PC runs this; credentials come from the
/// DPAPI agent vault; no payload carries credentials or customer contact data.
library;

import 'dart:async';
import 'dart:convert';

import 'demand_view.dart' show demandView;
import 'kitchen_day.dart';
import 'finance_sync_server.dart' show FinanceSyncServer;
import 'package:nohut_core/platform_status.dart';

import 'order_reporting.dart' show istanbulDay;
import 'personal_performance.dart';
import 'market_prices.dart' show trackedMarketProducts;
import 'review_repository.dart';
import 'review_sync_service.dart' show reviewRowsStateKey;
import 'campaign_menu.dart';
import 'customer_accounts.dart';
import 'sold_out.dart';
import 'pos_logic.dart' show Json;
import 'sales_view.dart';

/// `(rpcName, payload)` → `ok` | `stale_ignored`; throws on refusal/outage.
typedef ProjectionSink = Future<String> Function(String method, Map<String, Object?> payload);

const salesProjectionRanges = ['week', 'last4', 'month'];
/// Current and previous Istanbul month, the ones the Finans page opens first.
List<String> financeMonthsFor(String today) {
  final y = int.parse(today.substring(0, 4)), m = int.parse(today.substring(5, 7));
  final py = m == 1 ? y - 1 : y, pm = m == 1 ? 12 : m - 1;
  String f(int yy, int mm) => '$yy-${mm.toString().padLeft(2, '0')}';
  return [f(y, m), f(py, pm)];
}

Map<String, Object?> financeMonthPayload(Json state, String month, int revision, DateTime now) => {
  'month': month, 'sourceRevision': revision, 'calculatedAt': now.toUtc().toIso8601String(),
  'view': FinanceSyncServer.monthView(state, month),
};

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

/// RPC named parameters for one Platform kartları row. Pending mutations and
/// audit history stay on Windows; only verified, display-safe state leaves.
Map<String, Object?> platformStateArgs(PlatformCard c, int revision) {
  final j = c.toJson();
  final caps = j['capabilities'] as Map;
  return {
    'p_provider': c.provider,
    'p_connection_state': j['connectionState'],
    'p_working_status': j['workingStatus'],
    'p_verified_store_id': c.verifiedStoreId,
    'p_verified_store_name': c.verifiedStoreName,
    'p_last_verified_at': j['lastVerifiedAt'],
    'p_schedule_state': c.scheduleState,
    'p_working_hours': j['workingHours'],
    'p_can_toggle_store': caps['toggleStore'],
    'p_can_edit_hours': caps['editHours'],
    'p_can_toggle_catalog': caps['toggleCatalog'],
    'p_note': c.note,
    'p_source_revision': revision,
  };
}

/// Market Fiyat Takibi for the cloud Yönetici (owner 2026-12-21: "work like
/// the POS"). Read-only copy of the tracked products; no search or edit.
Map<String, Object?> marketPricesPayload(Json state, int revision, DateTime now) => {
  'calculatedAt': now.toUtc().toIso8601String(), 'sourceRevision': revision,
  'items': [
    for (final p in trackedMarketProducts(state).take(300))
      {for (final k in ['key', 'title', 'market', 'unit', 'priceCents', 'previousPriceCents',
          'lastCheckedAt', 'imageUrl']) if (p[k] != null) k: p[k]},
  ],
};

/// Geri Bildirimler (Trendyol GO etc.) for the cloud Yönetici: the same rows
/// and numbers as the Windows page. No customer identity is in the rows.
Map<String, Object?> platformReviewsPayload(Json state, int revision, DateTime now) {
  final rows = asReviewRows(state[reviewRowsStateKey]);
  final stats = reviewStats(rows);
  return {
    'calculatedAt': now.toUtc().toIso8601String(), 'sourceRevision': revision,
    'total': stats.total, 'average10': stats.average10,
    'unread': stats.unread, 'waiting': stats.waiting, 'answered': stats.answered,
    'distribution': {for (final e in stats.distribution.entries) '${e.key}': e.value},
    'reviews': [
      for (final r in queryReviews(rows, const ReviewQuery()).take(100))
        {
          'platform': r['platform'], 'reviewId': r['reviewId'], 'createdAt': r['createdAt'],
          'average': reviewStars10(r),
          'flavor': (r['rating'] as Map?)?['flavor'],
          'service': (r['rating'] as Map?)?['service'],
          'delivery': (r['rating'] as Map?)?['delivery'],
          'comment': r['comment'], 'products': r['products'],
          'replyStatus': replyStatusOf(r),
          'replyText': (r['reply'] as Map?)?['text'],
        },
    ],
  };
}

/// The two lists a phone needs at once (sale just taken, campaign just
/// changed): sent on the 5-second phone tick, only when they changed.
class PhoneListsReporter {
  final _sent = <String, String>{};

  Future<void> push({required Json state, required int revision, required DateTime now,
      required Future<void> Function(String kind, Map<String, Object?> payload) report}) async {
    final lists = {
      // payEdit: this build understands a corrected "aldım" (`replaces`).
      'ordering_menu': {'payEdit': true, 'products': orderingExtras(state, now: now.toUtc()), 'popular': bestSellerIds(state, now: now),
        // Sold out for today only: phones hide these ids.
        'soldOut': soldOutToday(state, now: now).toList()..sort(),
        // Bugün kaç falafel, kaç dürüm (owner 2026-12-24).
        'kitchen': kitchenDay(state, istanbulDay(now)).toJson(),
        'descriptions': menuDescriptions(state)},
      'open_accounts': {'accounts': openAccountRows(state)},
    };
    for (final e in lists.entries) {
      final fingerprint = jsonEncode(e.value);
      if (_sent[e.key] == fingerprint) continue;
      await report(e.key, {'calculatedAt': now.toUtc().toIso8601String(), 'sourceRevision': revision, ...e.value});
      _sent[e.key] = fingerprint;
    }
  }
}

List<Json> asReviewRows(Object? v) =>
    [if (v is List) for (final r in v) if (r is Map) Map<String, dynamic>.from(r)];

class ProjectionPushResult {
  const ProjectionPushResult(this.sent, this.failed, this.skipped);
  final int sent, failed, skipped;
}

class CloudProjectionReporter {
  CloudProjectionReporter({required this.state, required this.sink, this.platformCards,
      this.platformSink, this.ownerSink, this.googleSnapshot, DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  /// Owner read models (Market Fiyat, Google) and where to send them.
  final Future<void> Function(String kind, Map<String, Object?> payload)? ownerSink;
  /// Google profile + recent reviews, or null while Google is not connected.
  final Future<Map<String, Object?>?> Function()? googleSnapshot;
  DateTime? _googleAt;
  /// A phone reply was published: send the new Google state on the next push.
  void refreshGoogleSoon() => _googleAt = null;

  /// Current cards (already verified by the platform control) and where to send them.
  final Future<List<PlatformCard>> Function()? platformCards;
  final Future<void> Function(Map<String, Object?> args)? platformSink;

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
    for (final month in financeMonthsFor(today)) {
      await one('nohut_agent_report_finance_month', month, () => financeMonthPayload(s.data, month, s.revision, now));
    }
    final cards = platformCards, psink = platformSink;
    if (cards != null && psink != null) {
      try {
        for (final c in PlatformCard.completeSet(await cards())) {
          final args = platformStateArgs(c, s.revision);
          final key = 'platform:${c.provider}';
          final fingerprint = '${args['p_working_status']}|${args['p_connection_state']}|${args['p_last_verified_at']}|${args['p_note']}';
          final last = _pushed[key];
          if (last != null && last.$2 == fingerprint) { skipped++; continue; }
          try { await psink(args); _pushed[key] = (s.revision, fingerprint); sent++; } catch (_) { failed++; }
        }
      } catch (_) { failed++; }
    }
    final owner = ownerSink;
    if (owner != null) {
      Future<void> project(String kind, Map<String, Object?> payload, String fingerprint) async {
        final key = 'owner:$kind';
        final last = _pushed[key];
        if (last != null && last.$2 == fingerprint) { skipped++; return; }
        try { await owner(kind, payload); _pushed[key] = (s.revision, fingerprint); sent++; } catch (_) { failed++; }
      }
      final market = marketPricesPayload(s.data, s.revision, now);
      await project('market_prices', market, jsonEncode(market['items']));
      final reviews = platformReviewsPayload(s.data, s.revision, now);
      await project('platform_reviews', reviews, jsonEncode(reviews['reviews']));
      final g = googleSnapshot;
      // Google is an external API: at most every 10 minutes.
      if (g != null && (_googleAt == null || now.difference(_googleAt!) >= const Duration(minutes: 10))) {
        _googleAt = now;
        try {
          final snap = await g();
          if (snap != null) {
            await project('google_profile', {...snap, 'calculatedAt': now.toUtc().toIso8601String()}, jsonEncode(snap));
          }
        } catch (_) { failed++; }
      }
    }
    return ProjectionPushResult(sent, failed, skipped);
  }
}
