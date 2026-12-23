// 23 Dec 2026: the cloud was ahead of the restaurant computer. The full run is
// in cloud_http_integration_test.dart; here every case that must change nothing.
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/sync_outbox.dart';
import 'package:nohut_falafel_desktop/sync_recovery.dart';
import 'package:nohut_falafel_desktop/workforce.dart';
import 'package:sqlite3/sqlite3.dart';

Map<String, dynamic> answer({String status = 'ok', int last = 3, List<int> commandRevisions = const [11, 12]}) => {
  'status': status, 'last_acked_seq': last, 'last_acked_revision': 12,
  'transactions': [{'revision': 11, 'first_seq': 2, 'last_seq': 2}, {'revision': 12, 'first_seq': 3, 'last_seq': 3}],
  'commands': [for (final r in commandRevisions) {'revision': r, 'envelope': {'request_id': 'r$r', 'action_type': r == 99 ? 'print' : 'safe'}}],
};

RecoveryPlan plan(Map<String, dynamic> a, {int ack = 1, int local = 20}) =>
    planRecovery(a, ack: ack, localRevision: local, replayable: (e) => e['action_type'] == 'safe');

void main() {
  test('only a gap made completely of phone records is repaired', () {
    final p = plan(answer());
    expect((p.lastSeq, p.lastRevision, p.commands.length), (3, 12, 2));
    // A command that changed nothing (a print) is not run again.
    expect(plan(answer(commandRevisions: [11, 12, 99])).commands, hasLength(2));
    for (final bad in [answer(status: 'unknown_position'), answer(status: 'too_much'), answer(commandRevisions: [11]),
      answer(last: 4), {...answer(), 'transactions': null}]) {
      expect(() => plan(bad), throwsA(isA<RecoveryRefused>()));
    }
    expect(() => plan(answer(), ack: 3), throwsA(isA<RecoveryRefused>()));
    expect(() => plan(answer(), local: 11), throwsA(isA<RecoveryRefused>()), reason: 'the local revision must pass the cloud first');
    expect(() => planRecovery(answer(), ack: 1, localRevision: 20, replayable: (_) => false), throwsA(isA<RecoveryRefused>()));
  });

  test('waiting changes get new numbers once, the old rows are kept; a refusal changes nothing', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    createSyncTables(db);
    setSyncState(db, 'authority_epoch', 'e');
    setSyncState(db, 'last_acked_seq', '1');
    setSyncState(db, 'sync_stopped', '1');
    void put(int rev, String type, String body) => db.execute('INSERT INTO sync_outbox(event_id,revision,entity_type,entity_id,op,payload_json,payload_sha256,created_at) '
      'VALUES(?,?,?,?,?,?,?,?)', ['e:$rev:$type:core', rev, type, 'core', 'upsert', body, 'h$body', 't']);
    put(1, 'a', '0');
    db.execute("UPDATE sync_outbox SET acked_at='t' WHERE seq=1");
    put(10, 'a', '1');
    expect(() => renumberPending(db, ack: 1, cloudSeq: 5, cloudRevision: 12, at: 'n'), throwsA(isA<RecoveryRefused>()));
    expect(pendingOutbox(db).single['seq'], 2);
    expect(syncStateValue(db, 'sync_stopped'), '1');
    put(11, 'b', '2');
    put(13, 'a', '3');
    renumberPending(db, ack: 1, cloudSeq: 5, cloudRevision: 12, at: 'n');
    expect([for (final r in pendingOutbox(db)) (r['seq'], r['revision'], r['entity_type'], r['payload_json'])],
      [(6, 13, 'b', '2'), (7, 13, 'a', '3')]);
    expect(db.select('SELECT count(*) n FROM sync_outbox_replaced').first['n'], 3);
    expect((syncStateValue(db, 'last_acked_seq'), syncStateValue(db, 'sync_stopped')), ('5', null));
    put(14, 'c', '4');
    expect(pendingOutbox(db).last['seq'], 8);
  });

  test('a lost phone Çıkış on a record closed here with the plain button: both are in the history', () {
    Map<String, dynamic> state(String? end) => {'employees': [], 'shifts': [{'id': 'mw_1', 'employeeId': 2, 'source': 'manual',
      'start': '2026-12-22T08:06:00.000Z', 'end': end, 'breakMinutes': 0, 'updatedAt': '2026-12-22T10:05:05.681492Z', 'corrections': <dynamic>[]}]};
    final edit = {'id': 'mw_1', 'date': '2026-12-22', 'start': '11:06', 'end': '22:11', 'expectedUpdatedAt': '2026-12-22T10:05:05.681492Z'};
    bool insert(Map<String, dynamic> s, {int actor = 2}) => insertLostWorkEdit(s, edit, actorId: actor, actorName: 'Test', writtenAt: DateTime.utc(2026, 12, 22, 19, 11));
    final s = state('2026-12-23T08:10:00.000Z');
    expect(insert(s), true);
    final row = (s['shifts'] as List).single as Map, list = row['corrections'] as List;
    expect(row['end'], '2026-12-23T08:10:00.000Z');
    expect(list, hasLength(2));
    expect((list[0]['before']['end'], list[0]['after']['end']), (null, '2026-12-22T19:11:00.000Z'));
    expect(list[1]['before'], list[0]['after']);
    expect(list[1]['after']['end'], row['end']);
    final same = state('2026-12-22T19:11:00.000Z');
    expect(insert(same), true);
    expect((same['shifts'] as List).single['corrections'], hasLength(1));
    expect(insert(state(null), actor: 3), false, reason: 'never another person\'s record');
  });
}
