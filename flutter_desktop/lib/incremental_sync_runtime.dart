/// Windows-only continuous sync lifecycle. No new authority, reset,
/// snapshot or production credential is created by this service.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'cloud_finance_serializer.dart';
import 'cloud_platform_serializer.dart' show serializeTgoAudit;
import 'initial_sync_snapshot.dart' show encodeTyped;
import 'initial_sync.dart' show sha256Hex;
import 'sync_outbox.dart';
import 'sync_recovery.dart';
import 'sync_worker.dart';
import 'supabase_agent_transport.dart';
import 'windows_vault.dart';

/// Reuse precisely the first-sync encoder and stable source identities.
/// Fail closed if a local-only/unsupported event reaches the transport.
/// Never skip a sequence number or send raw local data.
class IncrementalTypedTransport implements SyncTransport {
  IncrementalTypedTransport(this.db, this.delegate);
  final Database db;
  final SyncTransport delegate;

  @override
  Future<IngestResult> ingest(SyncTransaction tx) async {
    final SyncTransaction typed;
    try {
      typed = encodeTyped(tx, CloudIdentityMap(db));
      for (final e in typed.events) {
        final supported = (const {'employees','shifts','timesheetWeeks','shiftPlans',
          'typed_finance','workforceSummaries','qrMenuState','notifications','dailyReports'}
            .contains(e.entityType) && e.entityId == 'core') ||
          (e.entityType == 'typed_catalog' && const {'localMenu','internalMenu','qrCategories','qrCampaigns'}.contains(e.entityId)) ||
          const {'typed_print','typed_platform'}.contains(e.entityType) ||
          (e.entityType == 'typed_ledger' && const {'combinedPayments','terminalAttempts','cashBook'}.contains(e.entityId)) ||
          (const {'typed_order','order_archive_marker'}.contains(e.entityType) &&
            RegExp(r'^[0-9]+$').hasMatch(e.entityId));
        if (!supported || e.op != 'upsert') {
          throw const SyncRejectedException('unsupported_incremental_projection');
        }
        if (e.eventId != '${typed.authorityEpoch}:${typed.sourceRevision}:${e.entityType}:${e.entityId}') {
          throw const SyncRejectedException('incremental_identity_mismatch');
        }
      }
    } on SyncRejectedException {
      rethrow;
    } catch (_) {
      throw const SyncRejectedException('invalid_incremental_projection');
    }
    return delegate.ingest(typed);
  }
}

/// Read the existing DPAPI agent vault on each attempted transaction, so a
/// deliberate credential recovery does not require a second worker. No secrets
/// are printed or copied into UI state.
abstract class ReconciliationCheckpoint {
  Future<Map<String, dynamic>> checkpointForEpoch(String expectedEpoch);
}

class VaultIncrementalTransport implements SyncTransport, ReconciliationCheckpoint, RecoverySource {
  VaultIncrementalTransport(this.vault);
  final WindowsVault vault;

  @override
  Future<Map<String, dynamic>> checkpointForEpoch(String expectedEpoch) async {
    final credentials = await AgentCredentials.load(vault);
    if (credentials == null ||
        credentials.authorityEpoch.replaceAll('-', '').toLowerCase() != expectedEpoch) {
      throw const AgentTransportException('authority_mismatch');
    }
    final transport = SupabaseAgentTransport(credentials);
    try { return await transport.checkpoint(); }
    finally { transport.close(); }
  }

  @override
  Future<Map<String, dynamic>> recovery(String expectedEpoch, int afterSeq, int afterRevision) async {
    final credentials = await AgentCredentials.load(vault);
    if (credentials == null ||
        credentials.authorityEpoch.replaceAll('-', '').toLowerCase() != expectedEpoch) {
      throw const AgentTransportException('authority_mismatch');
    }
    final transport = SupabaseAgentTransport(credentials);
    try { return await transport.recovery(afterSeq, afterRevision); }
    finally { transport.close(); }
  }

  @override
  Future<IngestResult> ingest(SyncTransaction tx) async {
    final AgentCredentials? credentials;
    try { credentials = await AgentCredentials.load(vault); }
    catch (_) { throw const SyncNetworkException('Bulut kasası okunamadı'); }
    if (credentials == null) throw const SyncNetworkException('Bulut cihazı bağlı değil');
    final transport = SupabaseAgentTransport(credentials);
    try { return await transport.ingest(tx); }
    finally { transport.close(); }
  }
}

/// One dedicated WAL connection, single flight, restart recovery and retry
/// ticks. Keep the connection alive until an in-flight flush finishes.
class IncrementalSyncRuntime extends ChangeNotifier {
  IncrementalSyncRuntime(this.db, this.transport, {
    this.interval = const Duration(seconds: 5),
    this.debounce = const Duration(seconds: 2),
    DateTime Function()? clock,
    this.ownsDatabase = true,
    this.replay,
    this.replayable,
    this.localRevision,
  }) : _clock = clock ?? (() => DateTime.now().toUtc()), worker = SyncWorker(db, IncrementalTypedTransport(db, transport), clock: clock);

  final DateTime Function() _clock;
  /// Applies a confirmed phone command again; true when it is in the local
  /// database afterwards. Null = no automatic repair.
  final bool Function(Map<String, dynamic> envelope)? replay;
  final bool Function(Map<String, dynamic> envelope)? replayable;
  final int Function()? localRevision;
  DateTime? _nextRepair;

  static IncrementalSyncRuntime open(String databasePath, File vaultFile, {
    bool Function(Map<String, dynamic>)? replay, bool Function(Map<String, dynamic>)? replayable,
    int Function()? localRevision}) {
    final db = sqlite3.open(databasePath, mode: OpenMode.readWrite);
    try {
      db.execute('PRAGMA busy_timeout=15000');
      return IncrementalSyncRuntime(db, VaultIncrementalTransport(WindowsVault(vaultFile)),
        replay: replay, replayable: replayable, localRevision: localRevision);
    } catch (_) { db.dispose(); rethrow; }
  }

  final Database db;
  final SyncTransport transport;
  final SyncWorker worker;
  final Duration interval, debounce;
  final bool ownsDatabase;
  Timer? _periodic, _commitTimer;
  Future<void>? _running;
  bool _closed = false;
  String? runtimeError;
  bool get busy => _running != null;
  bool get active => outboxEnabled(db) && syncStateValue(db,'initial_sync_state') == 'active';
  SyncStatus get status => worker.status();

  /// Explicit operator action only. Checkpoint comparison is read-only;
  /// the original pending groups are then retried through the ordinary
  /// idempotent worker, never acknowledged or altered by this method.
  bool get _repairedAuditStop {
    try {
      final groups = groupPending(db, limitEvents: 1);
      if (groups.isEmpty || groups.first.events.length != 1) return false;
      final e = groups.first.events.single;
      if (e.entityType != 'tgoOperationAudit' || e.entityId != 'core' ||
          e.op != 'upsert' || e.createdAt == null ||
          e.eventId != '${groups.first.authorityEpoch}:${groups.first.sourceRevision}:tgoOperationAudit:core' ||
          sha256Hex(e.payloadJson) != e.payloadSha256) return false;
      serializeTgoAudit(jsonDecode(e.payloadJson), e.createdAt!);
      return true;
    } catch (_) {
      return false;
    }
  }

  bool get canReconcile {
    final error = status.lastError ?? '';
    return !_closed && active && !busy && status.stopped &&
        transport is ReconciliationCheckpoint &&
        syncStateValue(db, 'remote_execution_blocked') == null &&
        (error == 'transport: rpc_refused' || error.startsWith('Ağ:') ||
          (error == 'transport: unsupported_incremental_projection' && _repairedAuditStop));
  }

  Future<void> reconcileAndRetry() {
    if (!canReconcile) return Future.value();
    final next = Future<void>.microtask(() async {
      try {
        final originalError = status.lastError;
        final epoch = syncStateValue(db, 'authority_epoch')?.replaceAll('-', '').toLowerCase();
        final ack = int.tryParse(syncStateValue(db, 'last_acked_seq') ?? '');
        final revision = int.tryParse(syncStateValue(db, 'last_acked_revision') ?? '');
        if (epoch == null || ack == null || revision == null || ack < 0 || revision < 0) {
          runtimeError = 'Yerel onay bilgisi eksik; kayıtlar korunuyor.';
          return;
        }
        final cp = await (transport as ReconciliationCheckpoint).checkpointForEpoch(epoch);
        if (_closed) return;
        if (!active || !status.stopped || status.lastError != originalError ||
            (originalError == 'transport: unsupported_incremental_projection' && !_repairedAuditStop) ||
            syncStateValue(db, 'remote_execution_blocked') != null ||
            syncStateValue(db, 'authority_epoch')?.replaceAll('-', '').toLowerCase() != epoch ||
            syncStateValue(db, 'last_acked_seq') != '$ack' ||
            syncStateValue(db, 'last_acked_revision') != '$revision' ||
            cp['last_acked_seq'] != ack || cp['last_acked_revision'] != revision) {
          runtimeError = 'Bulut ve yerel onay uyuşmuyor; kayıtlar korunuyor.';
          return;
        }
        final range = db.select('SELECT min(seq) AS first_seq, max(seq) AS last_seq, count(*) AS n '
            'FROM sync_outbox WHERE acked_at IS NULL').single;
        final first = range['first_seq'], last = range['last_seq'];
        if (first is! int || last is! int || first != ack + 1 ||
            range['n'] != last - first + 1) {
          runtimeError = 'Bekleyen sıra doğrulanamadı; kayıtlar korunuyor.';
          return;
        }
        runtimeError = null;
        await worker.flush(manual: true);
      } catch (_) {
        // Never print credentials, payloads or server error bodies.
        runtimeError = 'Mutabakat tamamlanamadı; kayıtlar korunuyor.';
        if (!_closed) {
          try { setSyncState(db, 'sync_stopped', '1'); } catch (_) {}
        }
      } finally {
        _running = null;
        if (!_closed) notifyListeners();
      }
    });
    _running = next;
    notifyListeners();
    return next;
  }

  /// The cloud already used our next numbers: see sync_recovery.dart.
  bool get canRepair => !_closed && active && status.stopped &&
      (status.lastError ?? '').startsWith('conflict') &&
      replay != null && replayable != null && localRevision != null && transport is RecoverySource &&
      syncStateValue(db, 'remote_execution_blocked') == null;

  /// The operator's "Şimdi Onar"; it also runs by itself every few minutes.
  Future<void> repairNow() {
    _nextRepair = null;
    return tick();
  }

  Future<void> _repair() async {
    _nextRepair = _clock().add(const Duration(minutes: 2));
    final epoch = syncStateValue(db, 'authority_epoch')?.replaceAll('-', '').toLowerCase();
    final ack = int.tryParse(syncStateValue(db, 'last_acked_seq') ?? '');
    final revision = int.tryParse(syncStateValue(db, 'last_acked_revision') ?? '');
    if (epoch == null || ack == null || revision == null) {
      runtimeError = 'Yerel onay bilgisi eksik; kayıtlar korunuyor.';
      return;
    }
    try {
      final answer = await (transport as RecoverySource).recovery(epoch, ack, revision);
      if (_closed || !canRepair || syncStateValue(db, 'last_acked_seq') != '$ack') return;
      final plan = planRecovery(answer, ack: ack, localRevision: localRevision!(), replayable: replayable!);
      for (final envelope in plan.commands) {
        if (!replay!(envelope)) {
          throw const RecoveryRefused('Telefondan gelen bir kayıt, bu bilgisayarda sonradan değişmiş; elle kontrol gerekli.');
        }
      }
      renumberPending(db, ack: ack, cloudSeq: plan.lastSeq, cloudRevision: plan.lastRevision,
        at: _clock().toUtc().toIso8601String());
      runtimeError = null;
    } on RecoveryRefused catch (e) {
      runtimeError = e.message;
    } on SyncNetworkException {
      runtimeError = 'Onarım için internet bekleniyor.';
    } on SyncRejectedException {
      runtimeError = 'Onarım bilgisi buluttan alınamadı; yeniden denenecek.';
    }
  }

  void start() {
    if (_closed || _periodic != null) return;
    _periodic = Timer.periodic(interval, (_) { unawaited(tick()); });
    unawaited(tick());
  }

  void notifyCommitted() {
    if (_closed) return;
    _commitTimer?.cancel();
    _commitTimer = Timer(debounce, () { unawaited(tick()); });
  }

  Future<void> tick() {
    if (_closed) return Future.value();
    final existing = _running;
    if (existing != null) return existing;
    // Defer the body so _running is assigned before any listeners run.
    final next = Future<void>.microtask(() async {
      try {
        if (canRepair && !(_nextRepair?.isAfter(_clock()) ?? false)) await _repair();
        if (!_closed && active) await worker.flush();
        if (!_closed && !status.stopped) runtimeError = null;
      } catch (_) {
        // Unanticipated local errors must remain visible, not repeatedly
        // retry an unknown transaction/ACK state.
        runtimeError = 'Yerel eşitleme hatası; kayıtlar korunuyor.';
        try {
          setSyncState(db, 'sync_stopped', '1');
          setSyncState(db, 'last_sync_error', 'incremental_runtime_error');
        } catch (_) {}
      } finally {
        _running = null;
        if (!_closed) notifyListeners();
      }
    });
    _running = next;
    return next;
  }

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    _periodic?.cancel();
    _commitTimer?.cancel();
    worker.dispose();
    final running = _running;
    if (ownsDatabase) {
      if (running == null) {
        db.dispose();
      } else {
        unawaited(running.whenComplete(db.dispose));
      }
    }
    super.dispose();
  }
}
