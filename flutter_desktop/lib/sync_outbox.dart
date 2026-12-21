/// Phase 2 / PR-04: local transactional outbox (spec V5.1 §4.4, §18.1).
///
/// * Events are written in the SAME SQLite transaction as the business
///   change they describe (no network call ever happens inside it).
/// * One event per changed entity row (`upsert` / `delete`) and per changed
///   top-level core key, carrying only the cloud-allowlisted projection
///   ([projectForCloud]); personal contact data never enters the outbox.
/// * Deterministic `event_id` = `<epoch>:<revision>:<type>:<id>` and a
///   SHA-256 over canonical JSON make retries idempotent.
/// * Disabled by default: the owner's first-sync wizard turns it on
///   (spec §5.1 step 8). While disabled nothing is recorded.
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as hash;
import 'package:sqlite3/sqlite3.dart';

import 'entity_storage.dart';
import 'sync_field_registry.dart';
import 'finance_sync_history.dart';
import 'catalog_sync_history.dart';
import 'receipt_sync_history.dart' show cloudPrintJobs, privateReceiptText;
import 'payment_ledger_sync.dart' show paymentLedgerCoreValue;
import 'pos_logic.dart' show orderTotalCents, orderPaidCents, orderDueCents;

void createSyncTables(Database db) {
  db.execute('''
    CREATE TABLE IF NOT EXISTS sync_outbox(
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      event_id TEXT UNIQUE NOT NULL,
      revision INTEGER NOT NULL,
      entity_type TEXT NOT NULL,
      entity_id TEXT NOT NULL,
      op TEXT NOT NULL CHECK(op IN ('upsert','delete')),
      payload_json TEXT NOT NULL,
      payload_sha256 TEXT NOT NULL,
      created_at TEXT NOT NULL,
      sent_at TEXT,
      acked_at TEXT,
      retry_count INTEGER NOT NULL DEFAULT 0,
      last_error TEXT
    )
  ''');
  // Additive for existing databases too: keep ordered pending reads bounded
  // independently of the retained acknowledged event history.
  db.execute('CREATE INDEX IF NOT EXISTS sync_outbox_pending '
      'ON sync_outbox(seq) WHERE acked_at IS NULL');
  db.execute(
    'CREATE TABLE IF NOT EXISTS sync_state(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
  );
}

String? syncStateValue(Database db, String key) {
  final rows = db.select('SELECT value FROM sync_state WHERE key=?', [key]);
  return rows.isEmpty ? null : rows.single['value'] as String;
}

void setSyncState(Database db, String key, String value) => db.execute(
  'INSERT OR REPLACE INTO sync_state(key,value) VALUES(?,?)',
  [key, value],
);

bool outboxEnabled(Database db) => syncStateValue(db, 'outbox_enabled') == '1';

/// Turns recording on and mints the authority epoch if there is none.
void enableOutbox(Database db) {
  // The outbox is fed by the per-entity diff; on a legacy single-JSON
  // database it would silently record nothing. Refuse instead.
  if (!isNormalized(db)) {
    throw const FormatException(
      'Senkronizasyon için veri taşıma (Phase 1B) tamamlanmış olmalı.',
    );
  }
  if (syncStateValue(db, 'authority_epoch') == null) {
    final r = Random.secure();
    final epoch = List.generate(16, (_) => r.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    setSyncState(db, 'authority_epoch', epoch);
  }
  setSyncState(db, 'outbox_enabled', '1');
}

/// Canonical JSON: map keys sorted recursively, no whitespace. The same
/// canonical form must be used by the server when it re-hashes (§18.1).
String canonicalJson(Object? value) {
  Object? sort(Object? v) {
    if (v is Map) {
      final keys = v.keys.map((k) => '$k').toList()..sort();
      return {for (final k in keys) k: sort(v[k])};
    }
    if (v is List) return [for (final x in v) sort(x)];
    return v;
  }

  return jsonEncode(sort(value));
}

class OutboxChange {
  const OutboxChange(this.entityType, this.entityId, this.op, this.row, {this.previousRow});
  final String entityType, entityId, op;

  /// Full local row (projected before storing); null for `delete`.
  final Object? row;
  final Object? previousRow;
}

/// Projects one entity row through the cloud allowlist.
Object? projectRow(String stateKey, Object? row) {
  final projected = projectForCloud({stateKey: [row]});
  final list = projected[stateKey];
  if(list is! List||list.isEmpty)return null;
  final result=list.single;
  void enrich(Map original,Map projected){
    final order=Map<String,dynamic>.from(original);
    projected['_windowsTotals']={'total_kurus':orderTotalCents(order),
      'paid_kurus':orderPaidCents(order),'due_kurus':orderDueCents(order)};
    final events=original['events'],ids=original['syncEventIds'];
    if(events is List){
      projected['_audit']=[for(var i=0;i<events.length;i++){
        'id':ids is List&&i<ids.length?ids[i]:null,
        // Existing customer-directory links embed a local customer name.
        // Retain the commercial action/time, never replicate that name.
        'message':'${events[i]}'.startsWith('Müşteri kaydı ile eşleştirildi · ')
          ? 'Müşteri bağlantısı değiştirildi · ${'${events[i]}'.split(' · ').last}'
          : '${events[i]}'.replaceAll(RegExp(r'(?<![0-9])(?:\+?90)?0?5[0-9]{9}(?![0-9])'),'[yerel iletişim bilgisi]'),
      }];
    }
  }
  if(row is Map&&result is Map){
    if(stateKey=='orders')enrich(row,result);
    if(stateKey=='deletedOrders'&&row['order'] is Map&&result['order'] is Map)enrich(row['order'] as Map,result['order'] as Map);
    if(stateKey=='trendyolGoOrders'&&row['customerNote'] is String){
      var note=privateReceiptText(row['customerNote'] as String,{'name':row['customerName'],'phone':row['customerPhone']});
      final address='${row['deliveryAddress']??''}'.trim();
      if(address.isNotEmpty)note=note.replaceAll(address,'[yerel iletişim bilgisi]');
      result['customerNote']=note;
    }
  }
  return result;
}

/// Projects one core top-level value; null when the key is not syncable.
Object? projectCore(String key, Object? value) =>
    projectForCloud({key: value})[key];

/// Diff the previous and next committed state using the cloud projection.
/// Frozen receipts use their dedicated typed audit contract. Local-only keys
/// must not produce even deletion events.
/// This only records local events; it is not a cloud transport or an
/// authorization to activate sync on production data.
List<OutboxChange> collectOutboxChanges(
  Map<String, dynamic> previous,
  Map<String, dynamic> next,
) {
  final changes = <OutboxChange>[];
  final entityKeys = {for (final kind in entityKinds) kind.stateKey};
  for (final kind in entityKinds) {
    final key = kind.stateKey;
    Map<String, Object?> byId(Map<String, dynamic> state) {
      final rows = key=='printJobs'?cloudPrintJobs(state):state[key];
      if (rows is! List) return {};
      if (rows.any((row) => row is! Map)) {
        throw const FormatException('Invalid sync entity row');
      }
      final ids = rowKeys(kind, rows);
      if (ids.toSet().length != ids.length) {
        throw const FormatException('Duplicate sync entity identity');
      }
      return {for (var i = 0; i < rows.length; i++) ids[i]: rows[i]};
    }

    final before = byId(previous), after = byId(next);
    for (final id in {...before.keys, ...after.keys}) {
      final oldRow = before[id], newRow = after[id];
      if (jsonEquals(oldRow, newRow)) continue;
      final oldProjection = oldRow == null ? null : projectRow(key, oldRow);
      final newProjection = newRow == null ? null : projectRow(key, newRow);
      if (jsonEquals(oldProjection, newProjection)) continue;
      changes.add(OutboxChange(
        key, id, newProjection == null ? 'delete' : 'upsert', newRow,
      ));
    }
  }
  for (final key in {...previous.keys, ...next.keys}) {
    if (entityKeys.contains(key)) continue;
    final before=paymentLedgerCoreValue(previous,key),after=paymentLedgerCoreValue(next,key);
    if (jsonEquals(before, after)) continue;
    final oldProjection = projectCore(key, before);
    final newProjection = projectCore(key, after);
    if (jsonEquals(oldProjection, newProjection)) continue;
    changes.add(OutboxChange(
      key, 'core', newProjection == null ? 'delete' : 'upsert', after, previousRow: before,
    ));
  }
  return changes;
}

/// The (op, payload) an outbox event carries for [change], or null when the
/// change is not syncable. Shared by the outbox writer and the first-sync
/// snapshot so both produce the same projection.
(String, Object?)? outboxPayload(Database db, OutboxChange change, String createdAt) {
  // Derived read projection (cloud_workforce_summary.dart): already the
  // exact cloud payload, never a state key.
  if (change.entityType == 'workforceSummaries') return ('upsert', change.row);
  Object? payload;
  var operation = change.op;
  if (change.op == 'delete') {
    payload = null;
  } else {
    payload = change.entityId == 'core'
        ? projectCore(change.entityType, change.row)
        : projectRow(change.entityType, change.row);
    // Not syncable (e.g. device settings, contact directory): skip.
    if (payload == null) return null;
    if (change.entityType == 'finance' && payload is Map<String,dynamic>) {
      payload = captureFinanceReversals(db,change.previousRow,payload,createdAt);
    }
  }
  if(catalogSyncSources.contains(change.entityType)){
    payload=captureCatalogRemovals(db,change.entityType,
        projectCore(change.entityType,change.previousRow),payload,createdAt);
    operation='upsert';
  }
  return (operation, payload);
}

/// Writes the events for one committed revision. Call inside the business
/// transaction, after the state rows are written.
int writeOutboxEvents(
  Database db, {
  required int revision,
  required String createdAt,
  required List<OutboxChange> changes,
}) {
  if (!outboxEnabled(db)) return 0;
  final epoch = syncStateValue(db, 'authority_epoch');
  if (epoch == null || epoch.isEmpty) {
    throw const FormatException('Sync authority epoch missing');
  }
  final insert = db.prepare(
    'INSERT INTO sync_outbox(event_id,revision,entity_type,entity_id,op,'
    'payload_json,payload_sha256,created_at) VALUES(?,?,?,?,?,?,?,?)',
  );
  var written = 0;
  try {
    for (final change in changes) {
      final projected = outboxPayload(db, change, createdAt);
      if (projected == null) continue;
      final (operation, payload) = projected;
      final body = canonicalJson(payload);
      insert.execute([
        '$epoch:$revision:${change.entityType}:${change.entityId}',
        revision,
        change.entityType,
        change.entityId,
        operation,
        body,
        hash.sha256.convert(utf8.encode(body)).toString(),
        createdAt,
      ]);
      written++;
    }
  } finally {
    insert.dispose();
  }
  return written;
}

/// Pending (not yet acknowledged) events, oldest first.
List<Map<String, Object?>> pendingOutbox(Database db, {int limit = 500}) => [
  for (final row in db.select(
    'SELECT * FROM sync_outbox WHERE acked_at IS NULL ORDER BY seq LIMIT ?',
    [limit],
  ))
    {for (final k in row.keys) k: row[k]},
];

/// Marks events up to and including [seq] acknowledged by the cloud. Only
/// a contiguous watermark may be acknowledged (spec §18.1: never skip a gap).
void ackOutboxThrough(Database db, int seq, String at) {
  db.execute('BEGIN IMMEDIATE');
  try {
    final previous = int.tryParse(syncStateValue(db, 'last_acked_seq') ?? '') ??
        db.select('SELECT coalesce(max(seq),0) AS n FROM sync_outbox WHERE acked_at IS NOT NULL').single['n'] as int;
    if (seq <= previous) { db.execute('COMMIT'); return; }
    final rows = db.select('SELECT seq,revision FROM sync_outbox WHERE acked_at IS NULL AND seq<=? ORDER BY seq', [seq]);
    if (rows.isEmpty || rows.first['seq'] != previous + 1 || rows.last['seq'] != seq || rows.length != seq - previous ||
        db.select('SELECT 1 FROM sync_outbox WHERE revision=? AND seq>? LIMIT 1', [rows.last['revision'], seq]).isNotEmpty) {
      throw const FormatException('ACK must cover complete contiguous transactions');
    }
    db.execute('UPDATE sync_outbox SET acked_at=? WHERE acked_at IS NULL AND seq<=?', [at, seq]);
    setSyncState(db, 'last_acked_seq', '$seq');
    setSyncState(db, 'last_acked_revision', '${rows.last['revision']}');
    setSyncState(db, 'last_sync_at', at);
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  }
}
