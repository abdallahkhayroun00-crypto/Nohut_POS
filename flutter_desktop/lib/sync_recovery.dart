/// The cloud is AHEAD of this computer (23 Dec 2026): the local database lost
/// its last seconds, so the numbers of its next changes were already used and
/// every upload answers "conflict".
///
/// What was lost here is still known: the cloud lists the transactions it
/// holds beyond the last local ACK and the phone commands this POS had
/// confirmed. When EVERY one of those transactions came from such a command,
/// the commands run again through the normal handlers (same request id, same
/// time stamps, so nothing is written twice), and the waiting changes go out
/// under new numbers. In any other case nothing is touched and the queue stays
/// stopped. No cloud record is deleted or rewound.
library;

import 'package:sqlite3/sqlite3.dart';

import 'sync_outbox.dart';

/// Reads `nohut_agent_recovery` for the local position.
abstract class RecoverySource {
  Future<Map<String, dynamic>> recovery(String expectedEpoch, int afterSeq, int afterRevision);
}

class RecoveryRefused implements Exception {
  const RecoveryRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

class RecoveryPlan {
  const RecoveryPlan(this.lastSeq, this.lastRevision, this.commands);
  final int lastSeq, lastRevision;
  final List<Map<String, dynamic>> commands;
}

/// Checks the cloud answer completely before anything is written.
/// [replayable] says whether a command only changes records (no print, no
/// platform or order side effect).
RecoveryPlan planRecovery(Map<String, dynamic> answer, {required int ack, required int localRevision,
    required bool Function(Map<String, dynamic> envelope) replayable}) {
  if (answer['status'] != 'ok') throw const RecoveryRefused('Bulut kaydı bu bilgisayarla eşleşmiyor; destek gerekli.');
  final seq = answer['last_acked_seq'], revision = answer['last_acked_revision'];
  final txs = answer['transactions'], raw = answer['commands'];
  if (seq is! int || revision is! int || txs is! List || raw is! List) {
    throw const RecoveryRefused('Bulut yanıtı okunamadı.');
  }
  if (seq <= ack) throw const RecoveryRefused('Bulut ile sıra aynı, içerik farklı; destek gerekli.');
  if (localRevision < revision) throw const RecoveryRefused('Onarım birkaç dakika içinde kendiliğinden denenecek.');
  final commands = <Map<String, dynamic>>[];
  final known = <int>{}, revisions = <int>{};
  for (final c in raw) {
    if (c is! Map || c['envelope'] is! Map || c['revision'] is! int) throw const RecoveryRefused('Bulut yanıtı okunamadı.');
    commands.add(Map<String, dynamic>.from(c['envelope'] as Map));
    known.add(c['revision'] as int);
  }
  var next = ack + 1;
  for (final t in txs) {
    if (t is! Map || t['first_seq'] != next || t['last_seq'] is! int || t['revision'] is! int) {
      throw const RecoveryRefused('Bulut sırası eksik; destek gerekli.');
    }
    next = (t['last_seq'] as int) + 1;
    revisions.add(t['revision'] as int);
    if (!known.contains(t['revision'])) {
      throw const RecoveryRefused('Bulutta bu bilgisayarda olmayan bir kasa kaydı var; destek gerekli.');
    }
  }
  if (next != seq + 1) throw const RecoveryRefused('Bulut sırası eksik; destek gerekli.');
  // A command without a transaction of its own (a print, or one this database
  // ran after the loss) left nothing to bring back.
  return RecoveryPlan(seq, revision, [for (final (i, c) in commands.indexed) if (revisions.contains(raw[i]['revision'])) if (replayable(c)) c else
    throw const RecoveryRefused('Telefondan gelen bir işlem elle kontrol edilmeli; destek gerekli.')]);
}

/// Puts everything still waiting into one new transaction after the cloud's
/// position. Every event carries the complete record, so the newest one of
/// each record is enough. The old rows stay in `sync_outbox_replaced`.
void renumberPending(Database db, {required int ack, required int cloudSeq, required int cloudRevision, required String at}) {
  db.execute('BEGIN IMMEDIATE');
  try {
    if (syncStateValue(db, 'last_acked_seq') != '$ack') throw const RecoveryRefused('Sıra bu arada değişti; yeniden denenecek.');
    final epoch = syncStateValue(db, 'authority_epoch');
    final rows = db.select('SELECT * FROM sync_outbox WHERE acked_at IS NULL ORDER BY seq');
    db.execute('CREATE TABLE IF NOT EXISTS sync_outbox_replaced AS SELECT *, \'\' AS replaced_at FROM sync_outbox WHERE 0');
    db.execute('INSERT INTO sync_outbox_replaced SELECT *, ? FROM sync_outbox WHERE acked_at IS NULL', [at]);
    db.execute('DELETE FROM sync_outbox WHERE acked_at IS NULL');
    final newest = <String, Row>{};
    for (final r in rows) {
      final key = '${r['entity_type']}:${r['entity_id']}';
      newest.remove(key);
      newest[key] = r;
    }
    if (rows.isNotEmpty) {
      final revision = rows.last['revision'] as int;
      if (revision <= cloudRevision) throw const RecoveryRefused('Onarım birkaç dakika içinde kendiliğinden denenecek.');
      var seq = cloudSeq;
      for (final r in newest.values) {
        db.execute('INSERT INTO sync_outbox(seq,event_id,revision,entity_type,entity_id,op,payload_json,payload_sha256,created_at) '
          'VALUES(?,?,?,?,?,?,?,?,?)', [++seq, '$epoch:$revision:${r['entity_type']}:${r['entity_id']}', revision,
          r['entity_type'], r['entity_id'], r['op'], r['payload_json'], r['payload_sha256'], r['created_at']]);
      }
    }
    // New changes continue after the cloud even when nothing was waiting.
    final counter = db.select("SELECT seq FROM sqlite_sequence WHERE name='sync_outbox'");
    if (counter.isEmpty) {
      db.execute("INSERT INTO sqlite_sequence(name,seq) VALUES('sync_outbox',?)", [cloudSeq]);
    } else {
      db.execute("UPDATE sqlite_sequence SET seq=max(?,(SELECT coalesce(max(seq),0) FROM sync_outbox)) WHERE name='sync_outbox'", [cloudSeq]);
    }
    setSyncState(db, 'last_acked_seq', '$cloudSeq');
    setSyncState(db, 'last_acked_revision', '$cloudRevision');
    setSyncState(db, 'last_recovery', '$at · $ack → $cloudSeq');
    db.execute("DELETE FROM sync_state WHERE key IN ('sync_stopped','last_sync_error','next_attempt_at')");
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  }
}
