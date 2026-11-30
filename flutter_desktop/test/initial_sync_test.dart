// Windows first full sync against an in-memory server that follows the
// PR #46 RPC rules (begin pins the manifest, staged uploads with hash and
// count checks, activation recomputes the manifest). The canonical JSON
// parity with real Postgres runs when NOHUT_PG_HOST points at a server.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/initial_sync.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/sync_outbox.dart';
import 'package:nohut_falafel_desktop/sync_worker.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/synthetic_pos.dart';

class FakeAgentServer implements InitialSyncTransport {
  final migrations = <String, Map<String, Object?>>{};
  final batches = <String, Map<String, Map<String, Object?>>>{};
  final calls = <String>[];
  int failUploadAfter = -1;
  bool offline = false;
  String? authorityEpoch;
  Map<String, Object?>? checkpoint;

  void _net(String op) {
    calls.add(op);
    if (offline) throw const InitialSyncNetworkException('bağlantı yok');
  }

  @override
  Future<Map<String, Object?>> begin({required String migrationId, required int snapshotRevision,
      required int snapshotSeq, required String manifestSha256, required bool backupVerified}) async {
    _net('begin');
    if (!backupVerified) throw const InitialSyncException('pre_sync_backup_required', 'yedek');
    final prior = migrations[migrationId];
    if (prior != null) {
      return {'status': prior['manifest_sha256'] == manifestSha256 ? 'duplicate' : 'conflict'};
    }
    migrations[migrationId] = {'status': 'uploading', 'manifest_sha256': manifestSha256,
      'snapshot_seq': snapshotSeq, 'snapshot_revision': snapshotRevision,
      if (authorityEpoch != null) 'authority_epoch': authorityEpoch};
    batches[migrationId] = {};
    return {'status': 'accepted'};
  }

  @override
  Future<Map<String, Object?>> uploadBatch({required String migrationId, required String batchId,
      required String category, required int itemCount, required String bodySha256,
      required String eventsJson}) async {
    _net('upload');
    if (failUploadAfter == 0) {
      failUploadAfter = -1;
      throw const InitialSyncNetworkException('kesildi');
    }
    if (failUploadAfter > 0) failUploadAfter--;
    final events = jsonDecode(eventsJson) as List;
    if (events.length != itemCount || events.length > 500) {
      throw const InitialSyncException('22023', 'count');
    }
    // The server re-canonicalizes what it received.
    if (sha256Hex(postgresCanonicalJson(events)) != bodySha256) {
      throw const InitialSyncException('22023', 'hash');
    }
    final m = migrations[migrationId]!;
    if (m['status'] != 'uploading') throw const InitialSyncException('42501', 'closed');
    final prior = batches[migrationId]![batchId];
    if (prior != null) {
      return {'status': prior['body_sha256'] == bodySha256 ? 'duplicate' : 'conflict'};
    }
    batches[migrationId]![batchId] = {'batch_id': batchId, 'category': category,
      'item_count': itemCount, 'body_sha256': bodySha256, 'events': events};
    return {'status': 'accepted'};
  }

  String _manifest(String id) {
    final lines = batches[id]!.values.toList()
      ..sort((a, b) => '${a['batch_id']}'.compareTo('${b['batch_id']}'));
    return sha256Hex(lines.map((b) =>
        '${b['category']}:${b['batch_id']}:${b['item_count']}:${b['body_sha256']}').join('\n'));
  }

  final promoted = <String, Set<String>>{};
  int promoteChunkSize = 5;
  int failPromoteAfter = -1;
  final promoteMaxBatches = <int>[];

  @override
  Future<Map<String, Object?>> promoteChunk({
    required String migrationId,
    required int expectedBatches,
    required String manifestSha256,
    int maxBatches = 5,
  }) async {
    _net('promoteChunk');
    promoteMaxBatches.add(maxBatches);
    if (failPromoteAfter == 0) {
      failPromoteAfter = -1;
      throw const InitialSyncNetworkException('promote kesildi');
    }
    if (failPromoteAfter > 0) failPromoteAfter--;
    final m = migrations[migrationId]!;
    if (m['status'] == 'active') {
      return {'status': 'already_active', 'remaining_batches': 0};
    }
    if (batches[migrationId]!.length != expectedBatches) {
      throw const InitialSyncException('22023', 'incomplete_batches');
    }
    if (_manifest(migrationId) != m['manifest_sha256'] || manifestSha256 != m['manifest_sha256']) {
      throw const InitialSyncException('22023', 'manifest');
    }
    m['status'] = 'verifying';
    final done = promoted.putIfAbsent(migrationId, () => <String>{});
    final pending = batches[migrationId]!.keys.where((id) => !done.contains(id)).toList()..sort();
    final take = promoteChunkSize < maxBatches ? promoteChunkSize : maxBatches;
    final slice = pending.take(take).toList();
    done.addAll(slice);
    final remaining = pending.length - slice.length;
    return {
      'status': remaining == 0 ? 'ready_to_activate' : 'in_progress',
      'migration_status': 'verifying',
      'promoted_this_call': slice.length,
      'promoted_total': done.length,
      'remaining_batches': remaining,
    };
  }

  @override
  Future<Map<String, Object?>> activate({required String migrationId, required int expectedBatches,
      required String manifestSha256}) async {
    _net('activate');
    final m = migrations[migrationId]!;
    if (m['status'] == 'active') return {'status': 'duplicate'};
    if (batches[migrationId]!.length != expectedBatches) {
      throw const InitialSyncException('22023', 'incomplete_batches');
    }
    if (_manifest(migrationId) != m['manifest_sha256'] || manifestSha256 != m['manifest_sha256']) {
      throw const InitialSyncException('22023', 'manifest');
    }
    m['status'] = 'active';
    return {'status': 'accepted'};
  }

  @override
  Future<Map<String, Object?>> abort({required String migrationId, String? reason}) async {
    _net('abort');
    migrations[migrationId]!['status'] = 'safely_aborted';
    batches[migrationId]!.clear();
    promoted.remove(migrationId);
    return {'status': 'safely_aborted'};
  }

  bool loseNextRecoverResponse = false;

  /// Mirrors `nohut_agent_recover_unbound_initial_sync` (atomic, idempotent).
  @override
  Future<Map<String, Object?>> recoverUnbound({required String migrationId, required int snapshotRevision,
      required int snapshotSeq, required String manifestSha256, required String localAuthorityEpoch}) async {
    _net('recoverUnbound');
    String key(Object? e) => '$e'.replaceAll('-', '').toLowerCase();
    Never refuse(String why) => throw InitialSyncException('42501', why);
    if (authorityEpoch == null || key(localAuthorityEpoch) == key(authorityEpoch)) refuse('not applicable');
    if (checkpoint != null) refuse('checkpoint');
    if (migrations.values.any((m) => m['status'] == 'active')) refuse('active');
    final m = migrations[migrationId];
    Map<String, Object?> answer(String status) {
      if (loseNextRecoverResponse) {
        loseNextRecoverResponse = false;
        throw const InitialSyncNetworkException('yanıt kayboldu');
      }
      return {'status': status, 'migration_id': migrationId};
    }
    if (m == null) return answer('not_found');
    if (key(m['authority_epoch']) != key(authorityEpoch) || m['snapshot_revision'] != snapshotRevision ||
        m['snapshot_seq'] != snapshotSeq || m['manifest_sha256'] != manifestSha256) {
      refuse('identity');
    }
    if (m['status'] == 'safely_aborted' && m['abort_reason'] == 'unbound_local_epoch') {
      return answer('already_recovered');
    }
    if (m['status'] != 'uploading' || batches[migrationId]!.isNotEmpty ||
        (promoted[migrationId]?.isNotEmpty ?? false)) {
      refuse('not recoverable');
    }
    m['status'] = 'safely_aborted';
    m['abort_reason'] = 'unbound_local_epoch';
    return answer('recovered');
  }

  @override
  Future<Map<String, Object?>> status({String? migrationId}) async {
    _net('status');
    migrationId ??= migrations.isEmpty ? null : migrations.keys.last;
    final m = migrations[migrationId];
    if (m == null) {
      return {'exists': false, if (authorityEpoch != null) 'authority_epoch': authorityEpoch,
        if (checkpoint != null) 'checkpoint': checkpoint};
    }
    return {'exists': true, 'migration_id': migrationId, ...m,
      if (checkpoint != null) 'checkpoint': checkpoint,
      'batches': [for (final b in batches[migrationId]!.values)
        {for (final k in ['batch_id', 'category', 'item_count', 'body_sha256']) k: b[k]}]};
  }
}

List<SnapshotCategory> categoriesFrom(Map<String, dynamic> state) => [
  SnapshotCategory('employees', [
    snapshotEvent('employees', 'core', [
      for (final e in (state['employees'] as List).cast<Map>())
        {'id': e['id'], 'name': e['name'], 'active': e['active'] == true},
    ]),
  ]),
  SnapshotCategory('orders', [
    for (final o in (state['orders'] as List).cast<Map>())
      snapshotEvent('typed_order', '${o['id']}', {'local_order_id': '${o['id']}',
        'status': '${o['status'] ?? ''}', 'note': 'Şube "1"\n'}),
  ]),
];

void main() {
  group('canonical JSON', () {
    test('matches the text Postgres produced for the same value', () {
      // Expected string captured from canonical_command_json on Postgres 16.
      final v = jsonDecode('{"b":1,"a":[true,null,"x\\"y\\\\z\\n\\t\\u0001/é😀"],'
          '"é":{"Z":-5,"_":0},"A":"\\u007f"}');
      expect(postgresCanonicalJson(v),
          '{"A":"\u007f","a":[true,null,"x\\"y\\\\z\\n\\t\\u0001/é😀"],"b":1,"é":{"Z":-5,"_":0}}');
    });

    test('refuses what the server refuses', () {
      for (final bad in <Object?>[
        1.5, 2.0, 9007199254740992, {'k': 'a\u0000b'}, {'😀': 1}, 'x\uD800',
      ]) {
        expect(() => postgresCanonicalJson(bad), throwsA(isA<CanonicalJsonException>()),
            reason: '$bad');
      }
      expect(postgresCanonicalJson(-9007199254740991), '-9007199254740991');
    });
  });

  group('batch plan', () {
    test('500 events per batch, stable ids, manifest over batch-id order', () {
      final events = [for (var i = 0; i < 1203; i++) snapshotEvent('typed_order', '$i', {'n': i})];
      final a = planBatches('m-1', [SnapshotCategory('orders', events)]);
      final b = planBatches('m-1', [SnapshotCategory('orders', events)]);
      expect(a.map((x) => x.itemCount), [500, 500, 203]);
      expect(a.map((x) => x.batchId), b.map((x) => x.batchId));
      expect(a.map((x) => x.batchId).toSet(), hasLength(3));
      expect(manifestSha256(a), manifestSha256(a.reversed));
      expect(manifestSha256(const []), sha256Hex(''));
      for (final x in a) {
        expect(sha256Hex(postgresCanonicalJson(jsonDecode(x.eventsJson))), x.bodySha256);
        expect(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
            .hasMatch(x.batchId), isTrue);
      }
    });

    test('splits by the jsonb text size, refuses one oversized event', () {
      final big = 'ş' * 1000; // 2000 bytes each
      final events = [for (var i = 0; i < 30; i++) snapshotEvent('notifications', '$i', big)];
      final plan = planBatches('m', [SnapshotCategory('n', events)], maxBytes: 10000);
      expect(plan.length, greaterThan(1));
      for (final p in plan) {
        expect(utf8.encode(p.eventsJson).length, lessThanOrEqualTo(10000));
      }
      expect(plan.fold<int>(0, (s, p) => s + p.itemCount), 30);
      expect(() => planBatches('m', [SnapshotCategory('n', events)], maxBytes: 1500),
          throwsA(isA<CanonicalJsonException>()));
      expect(() => snapshotEvent('orders', '1', {}), throwsA(isA<CanonicalJsonException>()));
    });
  });

  group('runner', () {
    late Directory dir;
    late PosStore store;
    late Database db;
    late FakeAgentServer server;
    late InitialSyncRunner runner;
    const backup = VerifiedBackup(backupId: 'b-1', revision: 1 << 30);

    InitialSyncPlan plan() {
      final snap = store.read();
      return planInitialSync(db, snapshotRevision: snap.revision,
          categories: categoriesFrom(snap.data));
    }

    setUp(() {
      dir = Directory.systemTemp.createTempSync('nohut-initial-sync');
      store = PosStore(databaseFile: '${dir.path}/db');
      store.replace(buildSyntheticState(40), store.read().revision);
      db = sqlite3.open('${dir.path}/db');
      server = FakeAgentServer();
      runner = InitialSyncRunner(db, server, clock: () => DateTime.utc(2026, 11, 28, 9));
    });
    tearDown(() {
      db.dispose();
      store.dispose();
      dir.deleteSync(recursive: true);
    });

    test('backup gate, upload, activate; increments wait for the snapshot', () async {
      final p = plan();
      expect(outboxEnabled(db), isTrue);
      expect(p.batchCount, 2);

      final noBackup = await runner.run();
      expect(noBackup.outcome, InitialSyncOutcome.stopped);
      expect(server.calls, ['status'], reason: 'begin never sent without a verified backup');

      // A change after the snapshot is an increment, held until activation.
      final s = store.read().data;
      ((s['orders'] as List).first as Map)['serviceStatus'] = 'Hazır';
      store.replace(s, store.read().revision);
      final worker = SyncWorker(db, _NoIngest());
      expect(await worker.flush(), 0);

      final r = await runner.run(backup: backup);
      expect(r.outcome, InitialSyncOutcome.active);
      expect(server.migrations[p.migrationId]!['status'], 'active');
      expect(server.promoteMaxBatches, everyElement(1),
          reason: 'one staged batch per promotion call keeps server work bounded');
      expect(server.promoteMaxBatches, hasLength(p.batchCount));
      expect(currentInitialSyncPlan(db)!.status, 'active');
      expect(initialSyncHoldsIncremental(db), isFalse);
      final pending = pendingOutbox(db);
      expect(pending, isNotEmpty);
      expect(pending.every((e) => (e['seq'] as int) > p.snapshotSeq), isTrue);
      expect(await runner.run(), isA<InitialSyncProgress>()
          .having((x) => x.outcome, 'outcome', InitialSyncOutcome.active));
    });

    test('different pending cloud migration blocks begin and preserves local plan', () async {
      final p = plan();
      await server.begin(migrationId: 'other-plan', snapshotRevision: 1, snapshotSeq: 0,
          manifestSha256: '0' * 64, backupVerified: true);
      server.calls.clear();
      final r = await runner.run(backup: backup);
      expect(r.outcome, InitialSyncOutcome.stopped);
      expect(currentInitialSyncPlan(db)!.lastError, 'remote_migration_conflict');
      expect(currentInitialSyncPlan(db)!.migrationId, p.migrationId);
      expect(plannedBatches(db, p.migrationId), hasLength(p.batchCount));
      expect(server.calls, ['status', 'status']);
      expect(server.migrations['other-plan']!['status'], 'uploading');
      expect(initialSyncHoldsIncremental(db), isTrue);
    });

    test('first sync never removes local data: Windows stays the source of truth', () async {
      final before = jsonEncode(store.read().data);
      final revision = store.read().revision;
      plan();
      final r = await runner.run(backup: backup);
      expect(r.outcome, InitialSyncOutcome.active);
      expect(jsonEncode(store.read().data), before, reason: 'no business row is changed or removed');
      expect(store.read().revision, revision, reason: 'the sync itself writes no POS revision');
    });

    test('a cut connection resumes and uploads only the missing batches', () async {
      final events = [for (var i = 0; i < 1100; i++) snapshotEvent('typed_order', '$i', {'n': i})];
      final snap = store.read();
      final p = planInitialSync(db, snapshotRevision: snap.revision,
          categories: [SnapshotCategory('orders', events)]);
      server.failUploadAfter = 1;
      final first = await runner.run(backup: backup);
      expect(first.outcome, InitialSyncOutcome.retryLater);
      expect(server.batches[p.migrationId], hasLength(1));
      expect(currentInitialSyncPlan(db)!.lastError, contains('network'));

      server.calls.clear();
      final second = await runner.run();
      expect(second.outcome, InitialSyncOutcome.active);
      expect(server.calls.where((c) => c == 'upload'), hasLength(2));
      expect(server.calls, isNot(contains('begin')));
    });

    test('stale snapshot, double plan and server abort are refused', () async {
      final snap = store.read();
      store.replace(snap.data, snap.revision);
      expect(() => planInitialSync(db, snapshotRevision: snap.revision,
          categories: categoriesFrom(snap.data)),
          throwsA(isA<InitialSyncException>().having((e) => e.code, 'code', 'stale_snapshot')));
      final p = plan();
      expect(() => plan(), throwsA(isA<InitialSyncException>()
          .having((e) => e.code, 'code', 'already_planned')));

      server.offline = true;
      expect((await runner.run(backup: backup)).outcome, InitialSyncOutcome.retryLater);
      server.offline = false;
      await server.begin(migrationId: p.migrationId, snapshotRevision: 0, snapshotSeq: 0,
          manifestSha256: p.manifestSha256, backupVerified: true);
      server.migrations[p.migrationId]!['status'] = 'safely_aborted';
      final r = await runner.run();
      expect(r.outcome, InitialSyncOutcome.stopped);
      expect(currentInitialSyncPlan(db)!.status, 'aborted');
      expect(initialSyncHoldsIncremental(db), isTrue, reason: 'no active snapshot yet');
    });

    test('a different batch already in the cloud stops the run', () async {
      final p = plan();
      await server.begin(migrationId: p.migrationId, snapshotRevision: 0, snapshotSeq: 0,
          manifestSha256: p.manifestSha256, backupVerified: true);
      final first = plannedBatches(db, p.migrationId).first;
      server.batches[p.migrationId]![first.batchId] = {'batch_id': first.batchId,
        'category': first.category, 'item_count': first.itemCount, 'body_sha256': '0' * 64};
      final r = await runner.run();
      expect(r.outcome, InitialSyncOutcome.stopped);
      expect(currentInitialSyncPlan(db)!.lastError, 'batch_conflict');
      expect(server.calls, isNot(contains('activate')));
    });

    test('QA-26: a rotated epoch stops a stale plan; cancel after a lost activation ack '
        'reconciles to active; QA-27: staged rows are deleted', () async {
      var p = plan();
      setSyncState(db, 'authority_epoch', 'f' * 32);
      final r = await runner.run(backup: backup);
      expect(r.outcome, InitialSyncOutcome.stopped);
      expect(currentInitialSyncPlan(db)!.lastError, 'epoch_rotated');
      expect(server.calls, isNot(contains('begin')));
      expect(plannedBatches(db, p.migrationId), isEmpty);

      p = plan();
      expect(p.authorityEpoch, 'f' * 32);
      await runner.run(backup: backup);
      expect(plannedBatches(db, p.migrationId), isEmpty, reason: 'deleted after activation');
      expect(currentInitialSyncPlan(db)!.status, 'active');

      // The server activated but Windows never heard it; the owner cancels.
      final snap = store.read();
      db.execute("UPDATE initial_sync_plan SET status='aborted'");
      setSyncState(db, 'initial_sync_state', 'planned');
      final q = planInitialSync(db, snapshotRevision: snap.revision,
          categories: categoriesFrom(snap.data));
      await server.begin(migrationId: q.migrationId, snapshotRevision: 0, snapshotSeq: 0,
          manifestSha256: q.manifestSha256, backupVerified: true);
      server.migrations[q.migrationId]!['status'] = 'active';
      server.calls.clear();
      await runner.abort();
      expect(server.calls, isNot(contains('abort')));
      expect(currentInitialSyncPlan(db)!.status, 'active');
      expect(initialSyncHoldsIncremental(db), isFalse);
    });

    test('owner abort clears the cloud staging and allows a new plan', () async {
      final p = plan();
      server.failUploadAfter = 0;
      await runner.run(backup: backup);
      await runner.abort();
      expect(plannedBatches(db, p.migrationId), isEmpty);
      expect(server.migrations[p.migrationId]!['status'], 'safely_aborted');
      expect(currentInitialSyncPlan(db)!.status, 'aborted');
      expect(plan().migrationId, isNot(p.migrationId));
    });

    group('recovery of a plan frozen under an unbound local epoch', () {
      const cloud = '12345678-1234-4234-8234-123456789abc';

      // The owner's shape: frozen before the cloud epoch was bound, begin
      // reached the cloud (which pinned its own epoch), nothing uploaded.
      Future<InitialSyncPlan> stuck({bool begun = true}) async {
        setSyncState(db, 'authority_epoch', 'a' * 32);
        final p = plan();
        server.authorityEpoch = cloud;
        if (begun) {
          await server.begin(migrationId: p.migrationId, snapshotRevision: p.snapshotRevision,
              snapshotSeq: p.snapshotSeq, manifestSha256: p.manifestSha256, backupVerified: true);
        }
        final r = await runner.run(backup: backup);
        expect(r.outcome, InitialSyncOutcome.stopped);
        expect(currentInitialSyncPlan(db)!.lastError,
            begun ? 'remote_authority_mismatch' : 'authority_mismatch_before_begin');
        server.calls.clear();
        return p;
      }

      test('retires the empty cloud row atomically, then a fresh plan binds and activates', () async {
        final old = await stuck();
        // A POS change while stuck stays in the outbox under the old epoch.
        final s = store.read().data;
        ((s['orders'] as List).first as Map)['serviceStatus'] = 'Hazır';
        store.replace(s, store.read().revision);
        final oldMaxSeq = db.select('SELECT max(seq) AS s FROM sync_outbox').single['s'] as int;

        final r = await runner.recoverUnboundPlan(backup: backup);
        expect(r.message, contains('güvenle kapatıldı'));
        expect(server.calls, ['status', 'recoverUnbound']);
        expect(server.migrations[old.migrationId]!['status'], 'safely_aborted');
        expect(currentInitialSyncPlan(db)!.status, 'aborted');
        expect(currentInitialSyncPlan(db)!.lastError, 'unbound_local_epoch');
        expect(store.read().data['orders'], isNotEmpty, reason: 'local data untouched');

        final snap = store.read();
        final fresh = planInitialSync(db, snapshotRevision: snap.revision,
            categories: categoriesFrom(snap.data), cloudAuthorityEpoch: cloud);
        expect(fresh.authorityEpoch, cloud.replaceAll('-', ''));
        expect(fresh.snapshotSeq, greaterThanOrEqualTo(oldMaxSeq));
        final done = await runner.run(backup: backup);
        expect(done.outcome, InitialSyncOutcome.active, reason: done.message);
        expect(pendingOutbox(db).where((e) => (e['seq'] as int) <= oldMaxSeq), isEmpty,
            reason: 'old-epoch rows are covered by the new snapshot and never sent');
      });

      test('lost response: honest message, then a repeat completes idempotently', () async {
        final old = await stuck();
        server.loseNextRecoverResponse = true;
        final first = await runner.recoverUnboundPlan(backup: backup);
        expect(first.outcome, InitialSyncOutcome.retryLater);
        expect(first.message, contains('tamamlanmış olabilir'));
        expect(first.message, isNot(contains('hiçbir şey değiştirilmedi')));
        expect(currentInitialSyncPlan(db)!.status, isNot('aborted'));
        expect(server.migrations[old.migrationId]!['status'], 'safely_aborted');
        final again = await runner.recoverUnboundPlan(backup: backup);
        expect(again.message, contains('güvenle kapatıldı'));
        expect(currentInitialSyncPlan(db)!.status, 'aborted');
      });

      test('no cloud row: retires only the local plan after the cloud says not_found', () async {
        final old = await stuck(begun: false);
        final r = await runner.recoverUnboundPlan(backup: backup);
        expect(r.message, contains('güvenle kapatıldı'));
        expect(server.calls, ['status', 'recoverUnbound']);
        expect(server.migrations, isEmpty);
        expect(currentInitialSyncPlan(db)!.migrationId, old.migrationId);
        expect(currentInitialSyncPlan(db)!.status, 'aborted');
      });

      test('locally closed plan whose cloud row stayed open is recovered too', () async {
        final old = await stuck();
        db.execute("UPDATE initial_sync_plan SET status='aborted', last_error='epoch_rotated' WHERE migration_id=?",
            [old.migrationId]);
        final r = await runner.recoverUnboundPlan(backup: backup);
        expect(r.message, contains('güvenle kapatıldı'));
        expect(server.migrations[old.migrationId]!['status'], 'safely_aborted');
        expect(currentInitialSyncPlan(db)!.lastError, 'unbound_local_epoch');
      });

      Future<void> refused({bool cloudCalled = true}) async {
        final before = currentInitialSyncPlan(db)!;
        final r = await runner.recoverUnboundPlan(backup: backup);
        expect(r.message, contains('hiçbir şey değiştirilmedi'));
        final after = currentInitialSyncPlan(db)!;
        expect(after.status, before.status);
        expect(after.lastError, before.lastError);
        expect(plannedBatches(db, after.migrationId), hasLength(after.batchCount));
        if (!cloudCalled) expect(server.calls, isNot(contains('recoverUnbound')));
      }

      test('refuses without a verified backup covering the plan', () async {
        await stuck();
        final r = await runner.recoverUnboundPlan(backup: null);
        expect(r.message, contains('yedek'));
        const old = VerifiedBackup(backupId: 'b-old', revision: 0);
        final r2 = await runner.recoverUnboundPlan(backup: old);
        expect(r2.message, contains('yedek'));
        expect(server.calls, isEmpty);
        expect(currentInitialSyncPlan(db)!.status, isNot('aborted'));
      });

      test('refuses when a batch reached the cloud (server re-checks atomically)', () async {
        final p = await stuck();
        final b = plannedBatches(db, p.migrationId).first;
        await server.uploadBatch(migrationId: p.migrationId, batchId: b.batchId, category: b.category,
            itemCount: b.itemCount, bodySha256: b.bodySha256, eventsJson: b.eventsJson);
        server.calls.clear();
        await refused();
        expect(server.migrations[p.migrationId]!['status'], 'uploading');
      });

      test('refuses when the cloud has a checkpoint', () async {
        await stuck();
        server.checkpoint = {'last_acked_seq': 3, 'last_acked_revision': 3};
        await refused(cloudCalled: false);
      });

      test('refuses when the cloud epoch actually matches', () async {
        final p = await stuck();
        server.authorityEpoch = 'a' * 32;
        server.migrations[p.migrationId]!['authority_epoch'] = 'a' * 32;
        await refused(cloudCalled: false);
      });

      test('refuses when local history was already acknowledged', () async {
        await stuck();
        setSyncState(db, 'last_acked_revision', '5');
        await refused(cloudCalled: false);
        setSyncState(db, 'last_acked_revision', '0');
        setSyncState(db, 'last_acked_seq', '5');
        await refused(cloudCalled: false);
      });

      test('refuses a plan that did not stop on an authority mismatch', () async {
        plan();
        await refused(cloudCalled: false);
        expect(server.calls, isEmpty);
      });

      test('a malformed cloud answer changes nothing locally', () async {
        await stuck();
        server.loseNextRecoverResponse = false;
        final bad = _MalformedRecover(server);
        final r = await InitialSyncRunner(db, bad).recoverUnboundPlan(backup: backup);
        expect(r.outcome, InitialSyncOutcome.retryLater);
        expect(currentInitialSyncPlan(db)!.status, isNot('aborted'));
      });

      test('offline before sending changes nothing', () async {
        await stuck();
        server.offline = true;
        final r = await runner.recoverUnboundPlan(backup: backup);
        expect(r.outcome, InitialSyncOutcome.retryLater);
        expect(r.message, contains('hiçbir şey değiştirilmedi'));
        expect(currentInitialSyncPlan(db)!.status, isNot('aborted'));
      });
    });

    test('QA-31: promotes in bounded chunks and resumes cleanly after a mid-promotion drop', () async {
      final events = [for (var i = 0; i < 1100; i++) snapshotEvent('typed_order', '$i', {'n': i})];
      final snap = store.read();
      final p = planInitialSync(db, snapshotRevision: snap.revision,
          categories: [SnapshotCategory('orders', events)]);
      expect(p.batchCount, 3);
      server.promoteChunkSize = 1;
      server.failPromoteAfter = 1;

      final first = await runner.run(backup: backup);
      expect(first.outcome, InitialSyncOutcome.retryLater);
      expect(server.migrations[p.migrationId]!['status'], 'verifying');
      expect(server.promoted[p.migrationId], hasLength(1));
      expect(server.calls, isNot(contains('activate')));

      server.calls.clear();
      final second = await runner.run();
      expect(second.outcome, InitialSyncOutcome.active);
      expect(server.calls.where((c) => c == 'upload'), isEmpty,
          reason: 'already-uploaded batches must not be re-uploaded during promotion resume');
      expect(server.calls.where((c) => c == 'promoteChunk'), hasLength(2));
      expect(server.calls.last, 'activate');
      expect(server.promoted[p.migrationId], hasLength(3));
      expect(server.migrations[p.migrationId]!['status'], 'active');
    });
  });

  test('parity with Postgres canonical_command_json and jsonb size',
      skip: Platform.environment['NOHUT_PG_HOST'] == null
          ? 'set NOHUT_PG_HOST to run against Postgres' : false, () async {
    final host = Platform.environment['NOHUT_PG_HOST']!;
    Future<String> sql(String q) async {
      final r = await Process.run('psql', ['-h', host, '-U', 'postgres', '-tAq', '-v',
        'ON_ERROR_STOP=1', '-c', q]);
      if (r.exitCode != 0) fail('${r.stderr}');
      return (r.stdout as String).replaceAll(RegExp(r'\n$'), '');
    }
    final setup = await Process.run('psql', ['-h', host, '-U', 'postgres', '-q', '-v',
      'ON_ERROR_STOP=1', '-f', 'test/fixtures/canonical_command_json.sql']);
    expect(setup.exitCode, 0, reason: '${setup.stderr}');
    final values = <Object?>[
      {'z': 1, 'Z': 2, 'é': 3, 'e': 4, '_': 5, ' ': 6, 'ab': 7, 'a': 8, 'ı': 9, 'İ': 10},
      ['tab\t', 'ctl\u0002\u001f', 'quote"\\', '/slash', 'ş ğ ü ö ç', '😀 emoji', '\u007f\u0080', ''],
      {'n': [0, -1, 9007199254740991, -9007199254740991], 'b': [true, false, null], 'e': {}, 'l': []},
      [for (final c in categoriesFrom(buildSyntheticState(5))) for (final e in c.events) e],
    ];
    for (final v in values) {
      final mine = canonicalWithSize(v);
      final lit = jsonEncode(v).replaceAll("'", "''");
      expect(await sql("select nohut_private.canonical_command_json('$lit'::jsonb)"), mine.text);
      expect(int.parse(await sql("select octet_length('$lit'::jsonb::text)")), mine.jsonbTextBytes);
    }
    final batches = planBatches('11111111-1111-4111-8111-111111111111',
        categoriesFrom(buildSyntheticState(5)));
    final rows = batches.map((b) => "('${b.category}','${b.batchId}'::uuid,${b.itemCount},'${b.bodySha256}')").join(',');
    expect(await sql("select encode(sha256(convert_to(string_agg(c||':'||id::text||':'||n::text||':'||h, "
        "E'\\n' order by id::text),'UTF8')),'hex') from (values $rows) v(c,id,n,h)"),
        manifestSha256(batches));
  });
}

class _NoIngest implements SyncTransport {
  @override
  Future<IngestResult> ingest(SyncTransaction tx) => throw StateError('must not send');
}

/// Answers the recovery RPC with something that is not a recovery result.
class _MalformedRecover extends FakeAgentServer {
  _MalformedRecover(FakeAgentServer base) {
    authorityEpoch = base.authorityEpoch;
    migrations.addAll(base.migrations);
    batches.addAll(base.batches);
  }
  @override
  Future<Map<String, Object?>> recoverUnbound({required String migrationId, required int snapshotRevision,
      required int snapshotSeq, required String manifestSha256, required String localAuthorityEpoch}) async =>
      {'status': 'ok'};
}
