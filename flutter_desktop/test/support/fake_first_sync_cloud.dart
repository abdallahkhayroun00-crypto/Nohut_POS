// Contract-faithful in-memory stand-in for the first-sync cloud RPCs
// (supabase/migrations/20261127171500_nohut_first_sync.sql). Test only.
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/first_sync.dart';
import 'package:nohut_falafel_desktop/sync_worker.dart';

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

