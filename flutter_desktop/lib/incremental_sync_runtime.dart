/// Windows-only continuous sync lifecycle. No new authority, reset,
/// snapshot or production credential is created by this service.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'cloud_finance_serializer.dart';
import 'initial_sync_snapshot.dart' show encodeTyped;
import 'sync_outbox.dart';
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
class VaultIncrementalTransport implements SyncTransport {
  VaultIncrementalTransport(this.vault);
  final WindowsVault vault;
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
  IncrementalSyncRuntime(this.db, SyncTransport transport, {
    this.interval = const Duration(seconds: 5),
    this.debounce = const Duration(seconds: 2),
    DateTime Function()? clock,
    this.ownsDatabase = true,
  }) : worker = SyncWorker(db, IncrementalTypedTransport(db, transport), clock: clock);

  static IncrementalSyncRuntime open(String databasePath, File vaultFile) {
    final db = sqlite3.open(databasePath, mode: OpenMode.readWrite);
    try {
      db.execute('PRAGMA busy_timeout=15000');
      return IncrementalSyncRuntime(db, VaultIncrementalTransport(WindowsVault(vaultFile)));
    } catch (_) { db.dispose(); rethrow; }
  }

  final Database db;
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
        if (!_closed && active) await worker.flush();
        runtimeError = null;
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
