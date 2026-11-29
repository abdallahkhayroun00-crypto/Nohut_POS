/// First synchronization, Windows side (spec §5; server contract:
/// supabase/migrations/20261127171500_nohut_first_sync.sql).
///
/// * The snapshot is built through the SAME projection + typed serializer
///   chain the incremental path uses: the whole current state is diffed from
///   an empty state, written to the outbox inside a transaction that is
///   ROLLED BACK (so the real outbox, history tables and sequence numbers are
///   untouched), then passed through the typed transports into a capturing
///   transport. Snapshot and incremental events can therefore never differ
///   in shape.
/// * The snapshot is persisted locally BEFORE any upload. A restart resumes
///   the same snapshot and manifest; rebuilding at a newer revision would no
///   longer match what the owner approved.
/// * `snapshot_seq` = highest outbox seq whose revision is covered by the
///   snapshot; after the server activates, those events are acknowledged
///   locally and incremental sync continues at `snapshot_seq + 1`.
/// * There is no login and no approval step in the Windows POS (owner
///   decision 2026-11-29). The enrolled agent token scopes everything; a
///   verified-backup SHA-256 must accompany `begin`, and the cloud only
///   applies the snapshot after its staged counts equal the manifest.
///   This class never sees a password or a provider token.
library;

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as hash;
import 'package:sqlite3/sqlite3.dart';

import 'cloud_catalog_serializer.dart';
import 'cloud_finance_serializer.dart';
import 'cloud_order_serializer.dart';
import 'cloud_payment_ledger_serializer.dart';
import 'cloud_platform_serializer.dart';
import 'cloud_receipt_serializer.dart';
import 'entity_storage.dart';
import 'pos_store.dart';
import 'sync_outbox.dart';
import 'sync_worker.dart';

class FirstSyncException implements Exception {
  const FirstSyncException(this.code, [this.detail]);
  final String code;
  final Object? detail;
  @override
  String toString() => 'FirstSync: $code${detail == null ? '' : ' ($detail)'}';
}

/// Same order as the production transport assembly: outermost first.
SyncTransport buildTypedTransportChain(CloudIdentityMap ids, SyncTransport last) =>
    TypedFinanceTransport(ids, TypedCatalogTransport(ids, TypedOrderTransport(ids,
      TypedReceiptTransport(ids, TypedPlatformTransport(ids, TypedPaymentLedgerTransport(ids, last))))));

class _Capture implements SyncTransport {
  SyncTransaction? tx;
  @override
  Future<IngestResult> ingest(SyncTransaction transaction) async {
    tx = transaction;
    return const IngestResult(IngestStatus.accepted);
  }
}

class FirstSyncBatch {
  FirstSyncBatch(this.ordinal, this.batchId, this.category, this.events)
      : sha256 = hash.sha256.convert(utf8.encode(canonicalJson(events))).toString();
  final int ordinal;
  final String batchId, category, sha256;
  final List<Map<String, Object?>> events;
}

class FirstSyncSnapshot {
  FirstSyncSnapshot(this.revision, this.seq, this.batches);
  final int revision, seq;
  final List<FirstSyncBatch> batches;

  Map<String, Object?> get manifest {
    final counts = <String, int>{};
    for (final b in batches) {
      for (final e in b.events) {
        final t = e['entity_type']! as String;
        counts[t] = (counts[t] ?? 0) + 1;
      }
    }
    return {
      'snapshot_revision': revision,
      'snapshot_seq': seq,
      'schema_version': syncSchemaVersion,
      'counts': counts,
    };
  }

  String get manifestSha256 => hash.sha256.convert(utf8.encode(canonicalJson(manifest))).toString();
  int get eventCount => batches.fold(0, (n, b) => n + b.events.length);
}

String _uuidFrom(String seed) {
  final h = hash.sha256.convert(utf8.encode(seed)).toString();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-5${h.substring(13, 16)}-a${h.substring(17, 20)}-${h.substring(20, 32)}';
}

/// Bounded batches: at most [maxEvents] entities and [maxBytes] of payload.
List<List<SyncEvent>> _chunk(List<SyncEvent> events, int maxEvents, int maxBytes) {
  final out = <List<SyncEvent>>[];
  var current = <SyncEvent>[], bytes = 0;
  for (final e in events) {
    final size = utf8.encode(e.payloadJson).length;
    if (current.isNotEmpty && (current.length >= maxEvents || bytes + size > maxBytes)) {
      out.add(current);
      current = [];
      bytes = 0;
    }
    current.add(e);
    bytes += size;
  }
  if (current.isNotEmpty) out.add(current);
  return out;
}

/// The serialized payloads must hash identically on both sides. The server
/// canonicalizes safe integers only (money is integer kuruş), so anything
/// else is refused here instead of failing at upload.
void _requireSafeNumbers(Object? v, String where) {
  if (v is double) throw FirstSyncException('non_integer_number', where);
  if (v is int && v.abs() > 9007199254740991) throw FirstSyncException('number_out_of_range', where);
  if (v is Map) {
    v.forEach((k, x) => _requireSafeNumbers(x, '$where.$k'));
  } else if (v is List) {
    for (final x in v) {
      _requireSafeNumbers(x, where);
    }
  }
}

Future<FirstSyncSnapshot> buildFirstSyncSnapshot(
  PosStore store,
  CloudIdentityMap ids, {
  int maxEvents = 200,
  int maxBytes = 1500000,
}) async {
  final db = store.authDatabase;
  if (!isNormalized(db)) throw const FirstSyncException('database_not_normalized');
  if (!outboxEnabled(db)) throw const FirstSyncException('outbox_disabled');
  final epoch = syncStateValue(db, 'authority_epoch');
  if (epoch == null || epoch.isEmpty) throw const FirstSyncException('authority_epoch_missing');
  final snap = store.read();
  final revision = snap.revision;
  final seq = db.select('SELECT COALESCE(MAX(seq),0) AS n FROM sync_outbox WHERE revision<=?', [revision]).single['n'] as int;
  final changes = collectOutboxChanges(emptyPosState(), snap.data);

  // Temporary rows use revision -1 so event ids can never collide with real
  // ones; the whole transaction is rolled back.
  final events = <SyncEvent>[];
  db.execute('BEGIN IMMEDIATE');
  try {
    writeOutboxEvents(db, revision: -1, createdAt: snap.updatedAt, changes: changes);
    final rows = db.select('SELECT event_id,entity_type,entity_id,op,payload_json,payload_sha256 FROM sync_outbox WHERE revision=-1 ORDER BY seq');
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      events.add(SyncEvent(
        seq: i + 1, eventId: r['event_id'] as String, entityType: r['entity_type'] as String, entityId: r['entity_id'] as String,
        op: r['op'] as String, payloadJson: r['payload_json'] as String, payloadSha256: r['payload_sha256'] as String,
        ordinal: i, createdAt: snap.updatedAt,
      ));
    }
  } finally {
    db.execute('ROLLBACK');
  }

  final capture = _Capture();
  final typed = events.isEmpty
      ? <SyncEvent>[]
      : await () async {
          try {
            await buildTypedTransportChain(ids, capture).ingest(
                SyncTransaction(authorityEpoch: epoch, sourceRevision: revision, events: events));
          } on SyncRejectedException catch (e) {
            throw FirstSyncException('projection_rejected', e.code);
          } on FormatException catch (e) {
            throw FirstSyncException('projection_invalid', e.message);
          }
          return capture.tx!.events;
        }();
  final wire = <Map<String, Object?>>[];
  for (final e in typed) {
    if (e.op != 'upsert') throw FirstSyncException('unexpected_delete', e.entityType);
    final payload = jsonDecode(e.payloadJson);
    _requireSafeNumbers(payload, '${e.entityType}/${e.entityId}');
    wire.add({'entity_type': e.entityType, 'entity_id': e.entityId, 'payload': payload});
  }
  final chunks = _chunk(typed, maxEvents, maxBytes);
  var offset = 0;
  final batches = <FirstSyncBatch>[];
  for (var i = 0; i < chunks.length; i++) {
    final slice = wire.sublist(offset, offset + chunks[i].length);
    offset += chunks[i].length;
    batches.add(FirstSyncBatch(i, _uuidFrom('nohut-first-sync:$epoch:$revision:$i'), 'snapshot-${i + 1}', slice));
  }
  return FirstSyncSnapshot(revision, seq, batches);
}

/// Server calls (Windows agent token scope). `SupabaseAgentTransport` is the
/// production implementation; tests use a fake.
abstract class FirstSyncTransport {
  Future<Map<String, Object?>> firstSyncStatus();
  Future<Map<String, Object?>> firstSyncBegin(Map<String, Object?> manifest, String manifestSha256, String backupSha256);
  Future<Map<String, Object?>> firstSyncStage(String migrationId, FirstSyncBatch batch);
  Future<Map<String, Object?>> firstSyncFinish(String migrationId);
  Future<Map<String, Object?>> firstSyncActivate(String migrationId, int limit);
  Future<Map<String, Object?>> firstSyncAbort(String migrationId);
}

enum FirstSyncPhase { none, beginning, uploading, verified, activating, active, failed, aborted }

class FirstSyncProgress {
  const FirstSyncProgress(this.phase, {this.stagedBatches = 0, this.totalBatches = 0, this.remaining, this.mismatch});
  final FirstSyncPhase phase;
  final int stagedBatches, totalBatches;
  final int? remaining;
  final Object? mismatch;
}

/// Local, resumable driver. Not wired to any button yet; the Windows-only
/// Bulut & Senkronizasyon screen will call [run] and show [progress].
class FirstSyncRunner {
  FirstSyncRunner(this.store, this.transport, this.ids, {this.onProgress, this.authorityEpoch, this.activationChunk = 200, this.batchEvents = 200, this.batchBytes = 1500000, DateTime Function()? clock})
      : _clock = clock ?? (() => DateTime.now().toUtc()) {
    _tables();
  }
  final PosStore store;
  final FirstSyncTransport transport;
  final CloudIdentityMap ids;
  final String? authorityEpoch;

  /// Called after every uploaded batch and every applied chunk (for the UI).
  final void Function(FirstSyncProgress)? onProgress;
  final int activationChunk, batchEvents, batchBytes;
  final DateTime Function() _clock;
  Database get _db => store.authDatabase;

  void _tables() => _db.execute('CREATE TABLE IF NOT EXISTS first_sync_batches('
      'ordinal INTEGER PRIMARY KEY,batch_id TEXT NOT NULL,category TEXT NOT NULL,'
      'events_json TEXT NOT NULL,sha256 TEXT NOT NULL,staged INTEGER NOT NULL DEFAULT 0)');

  static const _phaseKey = 'first_sync_phase';
  FirstSyncPhase get phase => FirstSyncPhase.values.firstWhere(
      (p) => p.name == (syncStateValue(_db, _phaseKey) ?? 'none'), orElse: () => FirstSyncPhase.none);
  void _setPhase(FirstSyncPhase p) => setSyncState(_db, _phaseKey, p.name);
  String? get migrationId => syncStateValue(_db, 'first_sync_migration');
  bool get isActive => phase == FirstSyncPhase.active;

  Map<String, Object?> get _manifest => jsonDecode(syncStateValue(_db, 'first_sync_manifest') ?? '{}') as Map<String, Object?>;

  FirstSyncProgress progress({int? remaining, Object? mismatch}) {
    final total = _db.select('SELECT COUNT(*) AS n FROM first_sync_batches').single['n'] as int;
    final staged = _db.select('SELECT COUNT(*) AS n FROM first_sync_batches WHERE staged=1').single['n'] as int;
    return FirstSyncProgress(phase, stagedBatches: staged, totalBatches: total, remaining: remaining, mismatch: mismatch);
  }

  /// Builds and stores the snapshot, begins the migration (with the verified
  /// backup's SHA-256), uploads every batch and asks the server to verify.
  Future<FirstSyncProgress> start({required String backupSha256}) async {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(backupSha256)) throw const FirstSyncException('backup_fingerprint_required');
    final p = phase;
    if (p != FirstSyncPhase.none && p != FirstSyncPhase.failed && p != FirstSyncPhase.aborted) {
      throw FirstSyncException('already_started', p.name);
    }
    final epoch = syncStateValue(_db, 'authority_epoch');
    if (authorityEpoch != null && epoch?.replaceAll('-', '').toLowerCase() != authorityEpoch!.replaceAll('-', '').toLowerCase()) {
      throw const FirstSyncException('authority_mismatch');
    }
    final snapshot = await buildFirstSyncSnapshot(store, ids, maxEvents: batchEvents, maxBytes: batchBytes);
    _db.execute('BEGIN IMMEDIATE');
    try {
      _db.execute('DELETE FROM first_sync_batches');
      final insert = _db.prepare('INSERT INTO first_sync_batches(ordinal,batch_id,category,events_json,sha256) VALUES(?,?,?,?,?)');
      try {
        for (final b in snapshot.batches) {
          insert.execute([b.ordinal, b.batchId, b.category, jsonEncode(b.events), b.sha256]);
        }
      } finally {
        insert.dispose();
      }
      setSyncState(_db, 'first_sync_manifest', jsonEncode(snapshot.manifest));
      setSyncState(_db, 'first_sync_manifest_sha', snapshot.manifestSha256);
      setSyncState(_db, 'first_sync_snapshot_seq', '${snapshot.seq}');
      _db.execute("DELETE FROM sync_state WHERE key='first_sync_migration'");
      setSyncState(_db, 'first_sync_backup_sha', backupSha256);
      _setPhase(FirstSyncPhase.beginning);
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    return _begin();
  }

  Future<FirstSyncProgress> _begin() async {
    Map<String, Object?> res;
    try {
      res = await transport.firstSyncBegin(_manifest, syncStateValue(_db, 'first_sync_manifest_sha')!, syncStateValue(_db, 'first_sync_backup_sha')!);
    } on SyncNetworkException {
      rethrow; // phase stays `beginning`; resume() will ask the server what happened
    } on SyncRejectedException catch (e) {
      _clearLocal(FirstSyncPhase.failed);
      throw FirstSyncException('begin_refused', e.code);
    }
    if (res['migration_id'] is! String) throw FirstSyncException('invalid_begin', res);
    setSyncState(_db, 'first_sync_migration', res['migration_id'] as String);
    _setPhase(FirstSyncPhase.uploading);
    return _upload();
  }

  Future<FirstSyncProgress> _upload() async {
    final mid = migrationId!;
    final rows = _db.select('SELECT ordinal,batch_id,category,events_json FROM first_sync_batches WHERE staged=0 ORDER BY ordinal');
    for (final r in rows) {
      final events = [for (final e in jsonDecode(r['events_json'] as String) as List) Map<String, Object?>.from(e as Map)];
      final batch = FirstSyncBatch(r['ordinal'] as int, r['batch_id'] as String, r['category'] as String, events);
      final res = await transport.firstSyncStage(mid, batch);
      if (res['status'] != 'staged' && res['status'] != 'duplicate') throw FirstSyncException('stage_refused', res['status']);
      _db.execute('UPDATE first_sync_batches SET staged=1 WHERE ordinal=?', [batch.ordinal]);
      onProgress?.call(progress());
    }
    final fin = await transport.firstSyncFinish(mid);
    if (fin['status'] == 'verified') {
      _setPhase(FirstSyncPhase.verified);
      return progress();
    }
    _setPhase(FirstSyncPhase.failed);
    return progress(mismatch: fin['mismatch']);
  }

  /// Everything in one go: snapshot → upload → verify → activate.
  Future<FirstSyncProgress> run({required String backupSha256}) async {
    final p = await start(backupSha256: backupSha256);
    return p.phase == FirstSyncPhase.verified ? activate() : p;
  }

  /// Continue after an interruption (app restart, network loss).
  Future<FirstSyncProgress> resume() async {
    switch (phase) {
      case FirstSyncPhase.beginning:
        final st = await transport.firstSyncStatus();
        final m = _manifest;
        final open = !{'none', 'failed', 'safely_aborted', 'active'}.contains(st['status']);
        if (open && st['snapshot_revision'] == m['snapshot_revision'] && st['snapshot_seq'] == m['snapshot_seq'] && st['migration_id'] is String) {
          setSyncState(_db, 'first_sync_migration', st['migration_id'] as String);
          _setPhase(FirstSyncPhase.uploading);
          return _upload();
        }
        // The begin call never reached the server: simply begin again.
        return _begin();
      case FirstSyncPhase.uploading:
        return _upload();
      case FirstSyncPhase.verified:
      case FirstSyncPhase.activating:
        return activate();
      default:
        return progress();
    }
  }

  /// Applies the verified, staged snapshot in chunks; resumable.
  Future<FirstSyncProgress> activate() async {
    final p = phase;
    if (p != FirstSyncPhase.verified && p != FirstSyncPhase.activating) throw FirstSyncException('not_ready', p.name);
    final mid = migrationId!;
    _setPhase(FirstSyncPhase.activating);
    while (true) {
      final res = await transport.firstSyncActivate(mid, activationChunk);
      if (res['status'] == 'active') break;
      if (res['status'] != 'applying') throw FirstSyncException('activate_refused', res['status']);
      onProgress?.call(progress(remaining: res['remaining'] as int?));
    }
    final seq = int.parse(syncStateValue(_db, 'first_sync_snapshot_seq') ?? '0');
    if (seq > 0) ackOutboxThrough(_db, seq, _clock().toIso8601String());
    _db.execute('DELETE FROM first_sync_batches');
    _setPhase(FirstSyncPhase.active);
    return progress(remaining: 0);
  }

  /// Abort before activation; the server drops its staging only.
  Future<FirstSyncProgress> abort() async {
    final mid = migrationId;
    if (mid != null && phase != FirstSyncPhase.active) {
      final res = await transport.firstSyncAbort(mid);
      if (res['status'] == 'failed') {
        _setPhase(FirstSyncPhase.failed); // live tables partly applied: owner recovery
        return progress(mismatch: res['note']);
      }
    }
    _clearLocal(FirstSyncPhase.aborted);
    return progress();
  }

  void _clearLocal(FirstSyncPhase p) {
    _db.execute('DELETE FROM first_sync_batches');
    _db.execute("DELETE FROM sync_state WHERE key IN ('first_sync_migration','first_sync_manifest','first_sync_manifest_sha','first_sync_snapshot_seq','first_sync_backup_sha')");
    _setPhase(p);
  }
}

/// Incremental sync must not run before the cloud accepted the snapshot.
bool firstSyncComplete(Database db) => syncStateValue(db, 'first_sync_phase') == 'active';
