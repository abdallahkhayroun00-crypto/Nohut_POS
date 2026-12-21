// Owner 2026-12-21: Yemeksepeti / Migros Yemek CSV day reports reach
// Supabase. Synthetic data only.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hash;
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_finance_serializer.dart';
import 'package:nohut_falafel_desktop/cloud_platform_serializer.dart';
import 'package:nohut_falafel_desktop/incremental_sync_runtime.dart';
import 'package:nohut_falafel_desktop/platform_net.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/sync_outbox.dart';
import 'package:nohut_falafel_desktop/sync_worker.dart';
import 'package:sqlite3/sqlite3.dart';

class _Capture implements SyncTransport {
  SyncTransaction? last;
  @override
  Future<IngestResult> ingest(SyncTransaction tx) async {
    last = tx;
    return const IngestResult(IngestStatus.accepted);
  }
}

const _epoch = '0123456789abcdef0123456789abcdef';

SyncTransaction _tx(OutboxChange change, Database db, {int revision = 9}) {
  const at = '2026-12-21T12:00:00.000Z';
  final (op, payload) = outboxPayload(db, change, at)!;
  final body = canonicalJson(payload);
  return SyncTransaction(authorityEpoch: _epoch, sourceRevision: revision, events: [
    SyncEvent(seq: 1, eventId: '$_epoch:$revision:${change.entityType}:${change.entityId}',
      entityType: change.entityType, entityId: change.entityId, op: op,
      payloadJson: body, payloadSha256: hash.sha256.convert(utf8.encode(body)).toString(),
      ordinal: 0, createdAt: at),
  ]);
}

void main() {
  Json state() {
    final s = emptyPosState();
    final now = DateTime.utc(2026, 12, 21, 9);
    saveManualDailyPlatformSale(s, source: 'Yemeksepeti', day: '2026-12-20',
      grossCents: 45000, orderCount: 2, reportedNetCents: 36000, now: now,
      importedOrders: [
        {'id': 'YS-1', 'time': '12:10', 'grossCents': 30000, 'netCents': 24000,
         'status': 'delivered', 'note': '', 'reportDetails': {'products': 'Synthetic Dürüm'}},
        {'id': 'YS-2', 'time': '13:15', 'grossCents': 15000, 'netCents': 12000,
         'status': 'delivered', 'note': 'waiting_fee'},
        {'id': 'YS-3', 'time': '14:00', 'grossCents': 9000, 'netCents': null,
         'status': 'cancelled', 'note': 'preventable_cancel'},
      ]);
    saveManualDailyPlatformSale(s, source: 'Migros Yemek', day: '2026-12-20',
      grossCents: 20000, now: now);
    saveManualDailyPlatformSale(s, source: 'Trendyol Go', day: '2026-12-20',
      grossCents: 70000, orderCount: 3, now: now);
    return s;
  }

  test('day reports become one typed_platform reports:core event, commercial facts only', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final changes = collectOutboxChanges(emptyPosState(), state())
        .where((c) => c.entityType == 'manualDailyPlatformSales').toList();
    expect(changes, hasLength(1));
    expect(changes.single.entityId, 'core');
    final capture = _Capture();
    await IncrementalTypedTransport(db, capture).ingest(_tx(changes.single, db));
    final event = capture.last!.events.single;
    expect(event.entityType, 'typed_platform');
    expect(event.entityId, 'reports:core');
    expect(event.eventId, '$_epoch:9:typed_platform:reports:core');
    final payload = jsonDecode(event.payloadJson) as Map;
    final days = payload['days'] as List;
    expect(days.map((d) => d['platform']), ['yemeksepeti', 'migros'],
      reason: 'Trendyol Go stays local: its orders come from the API');
    final ys = days.first as Map;
    expect(ys['gross_kurus'], 45000);
    expect(ys['reported_net_kurus'], 36000);
    expect((ys['orders'] as List).first, {
      'id': 'YS-1', 'opened_at': '2026-12-20T12:10:00+03:00',
      'gross_kurus': 30000, 'net_kurus': 24000, 'status': 'delivered'});
    expect((ys['orders'] as List).last['status'], 'cancelled');
    expect((days.last as Map)['orders'], isEmpty);
    final export = Platform.environment['NOHUT_EXPORT_PLATFORM_REPORTS'];
    if (export != null) File(export).writeAsStringSync(event.payloadJson);
    final text = event.payloadJson;
    for (final local in ['Synthetic Dürüm', 'waiting_fee', 'reportDetails', 'history', 'note']) {
      expect(text, isNot(contains(local)));
    }
  });

  test('replacing or withdrawing a day sends the full set again; removal is an empty set', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final before = state();
    final after = jsonDecode(jsonEncode(before)) as Json;
    final ms = manualDailyPlatformSale(after, 'Migros Yemek', '2026-12-20')!;
    saveManualDailyPlatformSale(after, source: 'Migros Yemek', day: '2026-12-20',
      grossCents: 20000, withdraw: true, expectedUpdatedAt: ms['updatedAt'] as String,
      now: DateTime.utc(2026, 12, 21, 10));
    final change = collectOutboxChanges(before, after)
        .singleWhere((c) => c.entityType == 'manualDailyPlatformSales');
    final typed = TypedPlatformTransport(CloudIdentityMap(db), _Capture()).encode(_tx(change, db));
    final days = (jsonDecode(typed.events.single.payloadJson) as Map)['days'] as List;
    expect(days.firstWhere((d) => d['platform'] == 'migros')['voided'], true);

    final removed = TypedPlatformTransport(CloudIdentityMap(db), _Capture()).encode(SyncTransaction(
      authorityEpoch: _epoch, sourceRevision: 10, events: [SyncEvent(seq: 2,
        eventId: '$_epoch:10:manualDailyPlatformSales:core', entityType: 'manualDailyPlatformSales',
        entityId: 'core', op: 'delete', payloadJson: 'null', payloadSha256: '', ordinal: 0,
        createdAt: '2026-12-21T12:05:00.000Z')]));
    expect(removed.events.single.op, 'upsert');
    expect((jsonDecode(removed.events.single.payloadJson) as Map)['days'], isEmpty);
  });

  test('malformed report rows are refused, never sent half', () {
    expect(() => serializePlatformReports([{'source': 'Yemeksepeti', 'day': '2026-12-20',
      'grossCents': 100, 'updatedAt': '2026-12-21T09:00:00.000Z', 'importedOrders': [
        {'id': 'x', 'time': '25:00', 'grossCents': 100, 'status': 'delivered'}]}],
      '2026-12-21T12:00:00Z'), throwsFormatException);
    expect(() => serializePlatformReports([{'source': 'Yemeksepeti', 'day': '2026-12-20',
      'grossCents': -5, 'updatedAt': '2026-12-21T09:00:00.000Z'}],
      '2026-12-21T12:00:00Z'), throwsFormatException);
  });
}
