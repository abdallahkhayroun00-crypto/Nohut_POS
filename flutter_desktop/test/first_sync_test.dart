// First synchronization, Windows side (synthetic data only). The cloud is a
// fake that follows the server contract in 20261127171500_nohut_first_sync.sql.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_finance_serializer.dart';
import 'package:nohut_falafel_desktop/first_sync.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/sync_outbox.dart';
import 'package:nohut_falafel_desktop/sync_worker.dart';
import 'package:sqlite3/sqlite3.dart';

class FakeCloud implements FirstSyncTransport {
  String status = 'none';
  String? migration;
  Map<String, Object?>? manifest;
  final staged = <String, String>{}; // batch id -> sha
  final events = <String, int>{}; // entity type -> count
  int failStageAfter = -1, stageCalls = 0, activateCalls = 0;
  bool loseBeginAck = false, rejectBegin = false;

  @override
  Future<Map<String, Object?>> firstSyncStatus() async => {
        'status': status,
        if (migration != null) ...{'migration_id': migration, 'snapshot_revision': manifest!['snapshot_revision'], 'snapshot_seq': manifest!['snapshot_seq']},
      };

  @override
  Future<Map<String, Object?>> firstSyncBegin(Map<String, Object?> m, String sha, String backup) async {
    if (rejectBegin) throw const SyncRejectedException('rpc_refused');
    expect(backup, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(sha, isNotEmpty);
    migration = 'm-1';
    manifest = m;
    status = 'backup_verified';
    if (loseBeginAck) {
      loseBeginAck = false;
      throw const SyncNetworkException('lost');
    }
    return {'status': 'backup_verified', 'migration_id': migration};
  }

  @override
  Future<Map<String, Object?>> firstSyncStage(String migrationId, FirstSyncBatch batch) async {
    stageCalls++;
    if (failStageAfter >= 0 && stageCalls > failStageAfter) throw const SyncNetworkException('offline');
    expect(migrationId, migration);
    expect(batch.events.length, lessThanOrEqualTo(2));
    if (staged.containsKey(batch.batchId)) return {'status': staged[batch.batchId] == batch.sha256 ? 'duplicate' : 'conflict'};
    staged[batch.batchId] = batch.sha256;
    for (final e in batch.events) {
      events.update(e['entity_type']! as String, (n) => n + 1, ifAbsent: () => 1);
    }
    status = 'uploading';
    return {'status': 'staged'};
  }

  @override
  Future<Map<String, Object?>> firstSyncFinish(String migrationId) async {
    final want = Map<String, Object?>.from(manifest!['counts']! as Map);
    final bad = <String, Object?>{
      for (final k in {...want.keys, ...events.keys}) if ((want[k] ?? 0) != (events[k] ?? 0)) k: {'manifest': want[k] ?? 0, 'staged': events[k] ?? 0},
    };
    if (bad.isNotEmpty) {
      status = 'failed';
      return {'status': 'failed', 'mismatch': bad};
    }
    status = 'verified_pending_activation';
    return {'status': 'verified'};
  }

  @override
  Future<Map<String, Object?>> firstSyncActivate(String migrationId, int limit) async {
    activateCalls++;
    if (status == 'verified_pending_activation') status = 'catching_up';
    if (activateCalls < 2) return {'status': 'applying', 'remaining': 1};
    status = 'active';
    return {'status': 'active'};
  }

  @override
  Future<Map<String, Object?>> firstSyncAbort(String migrationId) async {
    status = 'safely_aborted';
    staged.clear();
    return {'status': 'safely_aborted'};
  }
}

final _backup = 'b' * 64;

void main() {
  late Directory dir;
  late PosStore store;
  late Database probe;
  late FakeCloud cloud;
  late CloudIdentityMap ids;

  FirstSyncRunner runner({int batch = 2}) =>
      FirstSyncRunner(store, cloud, ids, batchEvents: batch, activationChunk: 1, clock: () => DateTime.utc(2026, 11, 29));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nohut-firstsync');
    final path = '${dir.path}/db.sqlite3';
    store = PosStore(databaseFile: path);
    probe = sqlite3.open(path);
    ids = CloudIdentityMap(store.authDatabase);
    cloud = FakeCloud();
    final s = store.read().data;
    s['localMenu'] = [
      {'id': 0, 'name': 'Falafel', 'category': 'wrap', 'price': 140, 'active': true},
    ];
    expect(store.replace(s, store.read().revision).ok, true);
    enableOutbox(store.authDatabase);
    // Business before the first sync: an employee-visible order with a phone.
    final snap = store.read();
    newLocalOrder(
      state: snap.data,
      source: 'Gel-Al',
      pickupChannel: 'Telefon',
      customer: {'name': 'Synthetic Customer', 'phone': '05550001122', 'time': '18:30'},
      productLines: [
        {'productId': 0, 'name': 'Falafel', 'qty': 2, 'price': 140, 'removed': <String>[], 'note': ''},
      ],
    );
    expect(store.replace(snap.data, snap.revision).ok, true);
  });
  tearDown(() {
    probe.dispose();
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  int outboxRows() => probe.select('SELECT COUNT(*) n FROM sync_outbox').single['n'] as int;

  test('snapshot covers the current state, hides contact data and leaves the real outbox untouched', () async {
    final before = outboxRows();
    final maxSeq = probe.select('SELECT MAX(seq) n FROM sync_outbox').single['n'] as int;
    final rev = store.read().revision;
    final snap = await buildFirstSyncSnapshot(store, ids, maxEvents: 2);
    expect(snap.revision, rev);
    expect(snap.seq, maxSeq);
    expect(outboxRows(), before, reason: 'building the snapshot must not write to the real outbox');
    expect(probe.select('SELECT seq FROM sqlite_sequence WHERE name=?', ['sync_outbox']).single['seq'], maxSeq);
    expect(snap.eventCount, greaterThan(2));
    expect(snap.batches.every((b) => b.events.length <= 2), true);
    final counts = snap.manifest['counts']! as Map;
    expect(counts.values.fold<int>(0, (a, b) => a + (b as int)), snap.eventCount);
    final all = jsonEncode([for (final b in snap.batches) b.events]);
    expect(all.contains('05550001122'), false, reason: 'phone number must never leave the PC');
    expect(all.contains('Synthetic Customer') && all.contains('"phone"'), false);
    // Deterministic: the same revision gives the same fingerprints.
    final again = await buildFirstSyncSnapshot(store, ids, maxEvents: 2);
    expect(again.manifestSha256, snap.manifestSha256);
    expect([for (final b in again.batches) b.batchId], [for (final b in snap.batches) b.batchId]);
  });

  test('snapshot events equal what the incremental path produced for the same entity', () async {
    final snap = await buildFirstSyncSnapshot(store, ids, maxEvents: 500);
    final types = {for (final b in snap.batches) for (final e in b.events) e['entity_type']};
    // Incremental typed events for the order's revision, through the same chain.
    final group = groupPending(probe).firstWhere((g) => g.events.any((e) => e.entityType == 'orders'));
    final capture = _Capture();
    await buildTypedTransportChain(ids, capture).ingest(group);
    final incremental = capture.tx!.events.where((e) => e.entityType == 'typed_order').toList();
    expect(incremental, isNotEmpty);
    for (final inc in incremental) {
      final match = [for (final b in snap.batches) ...b.events]
          .where((e) => e['entity_type'] == 'typed_order' && e['entity_id'] == inc.entityId)
          .toList();
      expect(match, hasLength(1));
      expect(types, contains('typed_order'));
      expect(jsonEncode(match.single['payload']), inc.payloadJson, reason: 'snapshot and incremental typed order differ');
    }
  });

  test('full flow: start → upload → verify → activate; local outbox acknowledged; incremental resumes', () async {
    final r = runner();
    final p = await r.start(backupSha256: _backup);
    expect(p.phase, FirstSyncPhase.verified);
    expect(p.stagedBatches, p.totalBatches);
    expect(cloud.status, 'verified_pending_activation');
    final a = await r.activate();
    expect(a.phase, FirstSyncPhase.active);
    expect(cloud.activateCalls, 2, reason: 'chunked apply resumes on the next call');
    expect(firstSyncComplete(probe), true);
    expect(pendingOutbox(probe), isEmpty, reason: 'events covered by the snapshot are acknowledged locally');
    expect(probe.select('SELECT COUNT(*) n FROM first_sync_batches').single['n'], 0);
    // A new commit after activation is the next outbox event.
    final snap = store.read();
    snap.data['localMenu'] = [
      {'id': 0, 'name': 'Falafel', 'category': 'wrap', 'price': 150, 'active': true},
    ];
    expect(store.replace(snap.data, snap.revision).ok, true);
    final next = pendingOutbox(probe);
    expect(next, isNotEmpty);
    expect(next.first['revision'], snap.revision + 1);
    expect((next.first['seq'] as int), greaterThan(int.parse(syncStateValue(probe, 'first_sync_snapshot_seq') ?? '0')));
    await expectLater(r.start(backupSha256: _backup), throwsA(isA<FirstSyncException>()), reason: 'cannot start twice');
  });

  test('interrupted upload resumes the SAME snapshot (even after new commits)', () async {
    final r = runner();
    cloud.failStageAfter = 1;
    await expectLater(r.start(backupSha256: _backup), throwsA(isA<SyncNetworkException>()));
    expect(r.phase, FirstSyncPhase.uploading);
    final firstManifest = syncStateValue(probe, 'first_sync_manifest_sha');
    // Business continues; the snapshot must not change.
    final snap = store.read();
    snap.data['localMenu'] = [
      {'id': 0, 'name': 'Falafel changed', 'category': 'wrap', 'price': 160, 'active': true},
    ];
    expect(store.replace(snap.data, snap.revision).ok, true);
    cloud.failStageAfter = -1;
    final restarted = runner(); // new instance, as after an app restart
    final p = await restarted.resume();
    expect(p.phase, FirstSyncPhase.verified);
    expect(syncStateValue(probe, 'first_sync_manifest_sha'), firstManifest);
    expect(cloud.staged.length, p.totalBatches);
  });

  test('lost begin acknowledgement adopts the server migration; a refused begin marks the attempt failed', () async {
    final r = runner();
    cloud.loseBeginAck = true;
    await expectLater(r.start(backupSha256: _backup), throwsA(isA<SyncNetworkException>()));
    expect(r.phase, FirstSyncPhase.beginning);
    final p = await runner().resume();
    expect(p.phase, FirstSyncPhase.verified);
    expect(r.migrationId, 'm-1');
    // Second scenario: the cloud refuses begin (e.g. first sync already completed).
    final dir2 = Directory.systemTemp.createTempSync('nohut-firstsync2');
    final store2 = PosStore(databaseFile: '${dir2.path}/db.sqlite3');
    try {
      enableOutbox(store2.authDatabase);
      final cloud2 = FakeCloud()..rejectBegin = true;
      final r2 = FirstSyncRunner(store2, cloud2, CloudIdentityMap(store2.authDatabase), batchEvents: 2);
      await expectLater(r2.start(backupSha256: _backup), throwsA(isA<FirstSyncException>()));
      expect(r2.phase, FirstSyncPhase.failed);
    } finally {
      store2.dispose();
      dir2.deleteSync(recursive: true);
    }
  });

  test('manifest mismatch is reported and leaves the database untouched; abort clears local state', () async {
    final r = runner();
    cloud.events['employees'] = 5; // stale server staging → mismatch
    final p = await r.start(backupSha256: _backup);
    expect(p.phase, FirstSyncPhase.failed);
    expect(p.mismatch, isA<Map>());
    expect(firstSyncComplete(probe), false);
    final a = await r.abort();
    expect(a.phase, FirstSyncPhase.aborted);
    expect(probe.select('SELECT COUNT(*) n FROM first_sync_batches').single['n'], 0);
    expect(pendingOutbox(probe), isNotEmpty, reason: 'nothing was acknowledged');
  });

  test('run() does snapshot, upload, verify and activation without any human step', () async {
    final p = await runner().run(backupSha256: _backup);
    expect(p.phase, FirstSyncPhase.active);
    expect(cloud.status, 'active');
    await expectLater(runner().start(backupSha256: 'not-a-sha'), throwsA(isA<FirstSyncException>()), reason: 'a backup fingerprint is still required');
  });

  test('refuses to run without the outbox or on a different authority', () async {
    probe.execute("UPDATE sync_state SET value='0' WHERE key='outbox_enabled'");
    await expectLater(buildFirstSyncSnapshot(store, ids), throwsA(isA<FirstSyncException>()));
    probe.execute("UPDATE sync_state SET value='1' WHERE key='outbox_enabled'");
    final wrong = FirstSyncRunner(store, cloud, ids, authorityEpoch: 'f' * 32);
    await expectLater(wrong.start(backupSha256: _backup), throwsA(isA<FirstSyncException>()));
  });
}

class _Capture implements SyncTransport {
  SyncTransaction? tx;
  @override
  Future<IngestResult> ingest(SyncTransaction t) async {
    tx = t;
    return const IngestResult(IngestStatus.accepted);
  }
}
