/// Post-activation reconciliation (owner: "مباشرة من بعد الربط"): compares what
/// this PC froze and uploaded against what the cloud reports for the same
/// migration, batch by batch (id, category, item count and body digest).
/// Pure and read-only — it never changes data.
library;

import 'package:sqlite3/sqlite3.dart' show Database;

class ReconciliationReport {
  const ReconciliationReport({
    required this.localItems,
    required this.cloudItems,
    required this.matchedBatches,
    required this.missingInCloud,
    required this.unexpectedInCloud,
    required this.mismatched,
    required this.cloudStatus,
  });
  final int localItems, cloudItems, matchedBatches;
  final List<String> missingInCloud, unexpectedInCloud, mismatched;
  final String cloudStatus;

  bool get ok => missingInCloud.isEmpty && unexpectedInCloud.isEmpty && mismatched.isEmpty &&
      localItems == cloudItems && cloudStatus == 'active';

  String get summary => ok
      ? 'Mutabakat tamam: $matchedBatches parti, $localItems kayıt bilgisayar ve bulutta aynı.'
      : 'Mutabakat farkı: bulutta eksik ${missingInCloud.length}, fazla ${unexpectedInCloud.length}, '
        'farklı ${mismatched.length} parti (bilgisayar $localItems, bulut $cloudItems kayıt, bulut durumu: $cloudStatus).';
}

/// [status] is the `nohut_agent_migration_status` payload.
ReconciliationReport reconcileFirstSync(Database db, String migrationId, Map<String, Object?> status) {
  // Staged batches while uploading; the digest ledger once activation removed them.
  var rows = db.select('SELECT batch_id, category, item_count, body_sha256 FROM initial_sync_batches WHERE migration_id = ?', [migrationId]);
  if (rows.isEmpty) {
    rows = db.select('SELECT batch_id, category, item_count, body_sha256 FROM initial_sync_ledger WHERE migration_id = ?', [migrationId]);
  }
  final local = {
    for (final r in rows)
      r['batch_id'] as String: (r['category'] as String, r['item_count'] as int, r['body_sha256'] as String),
  };
  final rawCloud = status['batches'];
  final cloud = <String, (String, int, String)>{};
  if (rawCloud is List) {
    for (final b in rawCloud.whereType<Map>()) {
      final id = b['batch_id'];
      final n = b['item_count'];
      if (id is String && n is int) cloud[id] = ('${b['category']}', n, '${b['body_sha256']}');
    }
  }
  final missing = <String>[], mismatched = <String>[];
  var matched = 0;
  for (final e in local.entries) {
    final c = cloud[e.key];
    if (c == null) {
      missing.add(e.key);
    } else if (c.$1 != e.value.$1 || c.$2 != e.value.$2 || c.$3 != e.value.$3) {
      mismatched.add(e.key);
    } else {
      matched++;
    }
  }
  return ReconciliationReport(
    localItems: local.values.fold(0, (n, v) => n + v.$2),
    cloudItems: cloud.values.fold(0, (n, v) => n + v.$2),
    matchedBatches: matched,
    missingInCloud: missing,
    unexpectedInCloud: [for (final k in cloud.keys) if (!local.containsKey(k)) k],
    mismatched: mismatched,
    cloudStatus: '${status['status']}',
  );
}
