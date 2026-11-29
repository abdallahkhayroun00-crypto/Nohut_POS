/// Builds the first-sync snapshot from one POS revision with the SAME code
/// path as incremental sync: every syncable entity is treated as an upsert
/// from an empty state, projected by the outbox allowlist and encoded by the
/// typed cloud serializers (finance → catalog → order → receipt → platform
/// → ledger, the production transport order). The cloud therefore receives
/// exactly what it would have received had sync been on from day one.
///
/// Read projections without an outbox event (`workforceSummaries`,
/// `qrMenuState`, `dailyReports`, `notifications`) are added from their own
/// Windows serializers (with `staffHours` strictly excluded from `dailyReports`).
library;

import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import 'cloud_catalog_serializer.dart';
import 'cloud_finance_serializer.dart';
import 'cloud_order_serializer.dart';
import 'cloud_payment_ledger_serializer.dart';
import 'cloud_platform_serializer.dart';
import 'cloud_qr_menu_bridge.dart';
import 'cloud_receipt_serializer.dart';
import 'cloud_workforce_summary.dart';
import 'daily_report.dart';
import 'initial_sync.dart';
import 'notification_events.dart';
import 'pos_logic.dart';
import 'sync_outbox.dart';
import 'sync_worker.dart';

class SnapshotBuild {
  const SnapshotBuild(this.categories, this.skipped, this.rejected);
  final List<SnapshotCategory> categories;

  /// Outbox entity types that have no typed cloud projection yet, with
  /// counts (e.g. local-only settings). Shown to the owner, never sent.
  final Map<String, int> skipped;

  /// Records the typed serializers refused (type → entity id → reason),
  /// e.g. a legacy platform order without supplier/store/package ids. The
  /// same records would also fail incremental sync; the owner must see
  /// them before starting, nothing is dropped silently.
  final Map<String, Map<String, String>> rejected;

  int get eventCount => categories.fold(0, (n, c) => n + c.events.length);
}

class _Discard implements SyncTransport {
  const _Discard();
  @override
  Future<IngestResult> ingest(SyncTransaction tx) => throw StateError('encode only');
}

/// The production encoder chain, used here only to encode (never sends).
SyncTransaction encodeTyped(SyncTransaction tx, CloudIdentityMap ids) {
  const sink = _Discard();
  var out = TypedFinanceTransport(ids, sink).encode(tx);
  out = TypedCatalogTransport(ids, sink).encode(out);
  out = TypedOrderTransport(ids, sink).encode(out);
  out = TypedReceiptTransport(ids, sink).encode(out);
  out = TypedPlatformTransport(ids, sink).encode(out);
  return TypedPaymentLedgerTransport(ids, sink).encode(out);
}

String _istanbulDay(DateTime now) {
  final tr = now.toUtc().add(const Duration(hours: 3));
  final y = tr.year.toString().padLeft(4, '0');
  final m = tr.month.toString().padLeft(2, '0');
  final d = tr.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

List<String> _recentDailyReportDays(Map<String, dynamic> state, DateTime now) {
  final days = <String>{_istanbulDay(now)};
  final dayRx = RegExp(r'^\d{4}-\d{2}-\d{2}');
  void collect(Object? raw) {
    final s = '$raw';
    final m = dayRx.firstMatch(s);
    if (m != null) days.add(m.group(0)!);
  }
  for (final o in asMaps(state['orders'])) {
    collect(o['createdAt'] ?? o['updatedAt']);
  }
  for (final s in asMaps(state['sales'])) {
    collect(s['date'] ?? s['at'] ?? s['createdAt']);
  }
  for (final l in asMaps(state['ledger'])) {
    collect(l['date'] ?? l['at'] ?? l['createdAt']);
  }
  final sorted = days.toList()..sort((a, b) => b.compareTo(a));
  return sorted.take(30).toList();
}

Map<String, Object?> _serializeDailyReportsSnapshot(Map<String, dynamic> state, DateTime now) {
  final reports = <Map<String, Object?>>[];
  final calcAt = now.toIso8601String();
  for (final day in _recentDailyReportDays(state, now)) {
    final rep = Map<String, Object?>.from(buildDailyReport(state, day, now: now, withComparison: false));
    // Owner rule: staffHours / workingHours must NEVER appear in Gün Sonu Raporu.
    rep.remove('staffHours');
    rep.remove('workingHours');
    reports.add({
      'day': day,
      'preliminary': rep['preliminary'] == true,
      'calculatedAt': calcAt,
      'report': rep,
    });
  }
  return {'reports': reports};
}

Map<String, Object?> _serializeNotificationsSnapshot(Map<String, dynamic> state, DateTime now) {
  final derived = deriveOperationalEvents(state);
  final items = <Map<String, Object?>>[];
  for (final ev in derived.take(100)) {
    final id = '${ev['eventId'] ?? ''}'.trim();
    final cat = '${ev['category'] ?? ''}'.trim();
    final title = '${ev['title'] ?? ''}'.trim();
    final createdAt = '${ev['createdAt'] ?? ''}'.trim();
    if (id.isEmpty || cat.isEmpty || title.isEmpty || createdAt.isEmpty) continue;
    final meta = notificationCategories[cat];
    if (meta == null || meta.clients.isEmpty) continue;
    final sev = switch ('${ev['severity'] ?? 'normal'}') {
      'high' => 'urgent',
      'low' => 'info',
      _ => 'warning',
    };
    items.add({
      'id': id,
      'category': cat,
      'severity': sev,
      if (meta.permission != null) 'requiredPermission': meta.permission,
      'clients': meta.clients,
      'title': title,
      'body': '${ev['body'] ?? ''}',
      'createdAt': createdAt,
    });
  }
  return {'items': items};
}

/// [state] must be the data of [revision] (see `PosStore.read`). Call
/// `PosStore.prepareCloudOrderIdentities` first so every order, receipt and
/// payment has its persistent cloud identity.
SnapshotBuild buildSnapshotCategories(Database db, {
  required Map<String, dynamic> state,
  required int revision,
  required String sourceUpdatedAt,
  required String authorityEpoch,
  DateTime? now,
  String? qrLink,
}) {
  createSyncTables(db);
  final changes = collectOutboxChanges(<String, dynamic>{}, state);
  final events = <SyncEvent>[];
  for (final change in changes) {
    final projected = outboxPayload(db, change, sourceUpdatedAt);
    if (projected == null) continue;
    final (op, payload) = projected;
    final body = canonicalJson(payload);
    events.add(SyncEvent(
      seq: events.length + 1,
      ordinal: events.length,
      eventId: '$authorityEpoch:$revision:${change.entityType}:${change.entityId}',
      entityType: change.entityType,
      entityId: change.entityId,
      op: op,
      payloadJson: body,
      payloadSha256: sha256Hex(body),
      createdAt: sourceUpdatedAt,
    ));
  }
  final ids = CloudIdentityMap(db);
  final byType = <String, List<Map<String, Object?>>>{};
  final skipped = <String, int>{};
  final rejected = <String, Map<String, String>>{};
  // One event at a time, so one bad record is reported, not fatal.
  for (final raw in events) {
    final SyncEvent e;
    try {
      e = encodeTyped(SyncTransaction(authorityEpoch: authorityEpoch,
          sourceRevision: revision, events: [raw]), ids).events.single;
    } on FormatException catch (err) {
      (rejected[raw.entityType] ??= {})[raw.entityId] = err.message;
      continue;
    } on SyncRejectedException catch (err) {
      (rejected[raw.entityType] ??= {})[raw.entityId] = err.code;
      continue;
    }
    if (!snapshotEntityTypes.contains(e.entityType) || e.op != 'upsert') {
      skipped.update(e.entityType, (n) => n + 1, ifAbsent: () => 1);
      continue;
    }
    byType.putIfAbsent(e.entityType, () => [])
        .add(snapshotEvent(e.entityType, e.entityId, jsonDecode(e.payloadJson)));
  }
  final at = (now ?? DateTime.now()).toUtc();
  byType['workforceSummaries'] = [
    snapshotEvent('workforceSummaries', 'core', serializeWorkforceSummaries(state, now: at)),
  ];
  byType['qrMenuState'] = [
    snapshotEvent('qrMenuState', 'core', serializeQrMenuCloudState(state, link: qrLink, now: at)),
  ];
  final dailyPayload = _serializeDailyReportsSnapshot(state, at);
  if ((dailyPayload['reports'] as List).isNotEmpty) {
    byType['dailyReports'] = [
      snapshotEvent('dailyReports', 'core', dailyPayload),
    ];
  }
  final notifPayload = _serializeNotificationsSnapshot(state, at);
  if ((notifPayload['items'] as List).isNotEmpty) {
    byType['notifications'] = [
      snapshotEvent('notifications', 'core', notifPayload),
    ];
  }
  final order = snapshotEntityTypes.toList();
  return SnapshotBuild([
    for (final type in order)
      if (byType[type] case final list? when list.isNotEmpty) SnapshotCategory(type, list),
  ], skipped, rejected);
}
