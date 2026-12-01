import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_invite_dispatch_guard.dart';
import 'package:nohut_falafel_desktop/sync_outbox.dart';
import 'package:sqlite3/sqlite3.dart';

const epoch = '20000000-0000-4000-8000-000000000002';
const checkpoint = <String, dynamic>{
  'last_acked_seq': 51,
  'last_acked_revision': 8394,
};

void main() {
  late Directory directory;
  late Database db;
  late CloudInviteDispatchGuard guard;

  void reserve({int employeeId = 12, String authority = epoch,
      Map<String, dynamic> cp = checkpoint}) =>
      guard.reserve(employeeId: employeeId, authorityEpoch: authority,
        checkpoint: cp);

  Matcher failure(String code) => throwsA(isA<CloudInviteGuardException>()
      .having((e) => e.code, 'code', code));

  setUp(() {
    directory = Directory.systemTemp.createTempSync('nohut-invite-');
    db = sqlite3.open('${directory.path}/test.sqlite');
    createSyncTables(db);
    setSyncState(db, 'authority_epoch', epoch.replaceAll('-', ''));
    setSyncState(db, 'outbox_enabled', '1');
    setSyncState(db, 'initial_sync_state', 'active');
    setSyncState(db, 'last_acked_seq', '51');
    setSyncState(db, 'last_acked_revision', '8394');
    guard = CloudInviteDispatchGuard(db);
  });

  tearDown(() {
    db.dispose();
    directory.deleteSync(recursive: true);
  });

  test('pending reservation survives restart and blocks reissue per employee', () {
    reserve();
    expect(guard.status(12), 'dispatch_started');
    db.dispose();
    db = sqlite3.open('${directory.path}/test.sqlite');
    guard = CloudInviteDispatchGuard(db);
    expect(() => reserve(), failure('cloud_invite_reconciliation_required'));
    reserve(employeeId: 13);
    guard.confirm(13);
    expect(guard.status(13), 'issued');
    expect(() => reserve(employeeId: 13),
      failure('cloud_invite_reconciliation_required'));
    expect(guard.status(12), 'dispatch_started');
  });

  test('second connection cannot reserve same employee', () {
    final other = sqlite3.open('${directory.path}/test.sqlite');
    try {
      reserve();
      expect(() => CloudInviteDispatchGuard(other).reserve(
        employeeId: 12, authorityEpoch: epoch, checkpoint: checkpoint),
        failure('cloud_invite_reconciliation_required'));
    } finally {
      other.dispose();
    }
  });

  test('sync stop, restore, wrong authority and checkpoint mismatch refuse', () {
    for (final entry in {
      'sync_stopped': '1',
      'remote_execution_blocked': '1',
      'last_sync_error': 'rpc_refused',
      'outbox_enabled': '0',
      'initial_sync_state': 'planned',
    }.entries) {
      final previous = syncStateValue(db, entry.key);
      setSyncState(db, entry.key, entry.value);
      expect(() => reserve(), failure('cloud_sync_not_ready'));
      if (previous == null) {
        db.execute('DELETE FROM sync_state WHERE key=?', [entry.key]);
      } else {
        setSyncState(db, entry.key, previous);
      }
    }
    expect(() => reserve(authority: 'different'), failure('cloud_sync_not_ready'));
    expect(() => reserve(cp: {'last_acked_seq': 50, 'last_acked_revision': 8394}),
      failure('cloud_sync_not_ready'));
    expect(() => reserve(cp: {'last_acked_seq': 51, 'last_acked_revision': 8393}),
      failure('cloud_sync_not_ready'));
    expect(guard.status(12), isNull);
  });

  test('pending outbox prevents invitation even if checkpoint matches', () {
    db.execute("INSERT INTO sync_outbox(seq,event_id,revision,entity_type,entity_id,op,payload_json,payload_sha256,created_at) VALUES(52,'synthetic',8395,'employees','12','upsert','{}','synthetic','2026-12-01T00:00:00Z')");
    expect(() => reserve(), failure('cloud_sync_not_ready'));
    expect(guard.status(12), isNull);
    expect(db.select('SELECT seq FROM sync_outbox').single['seq'], 52);
  });

  test('confirmation never creates or clears an unrelated reservation', () {
    expect(() => guard.confirm(12),
      failure('cloud_invite_reconciliation_required'));
    reserve();
    guard.confirm(12);
    expect(() => guard.confirm(12),
      failure('cloud_invite_reconciliation_required'));
    expect(guard.status(12), 'issued');
    expect(guard.status(13), isNull);
  });
  test('renewal reservation is generation-bound and survives restart', () {
    const old = '60000000-0000-4000-8000-000000000006';
    void renew() => guard.reserve(employeeId:12,authorityEpoch:epoch,
      checkpoint:checkpoint,expectedInviteId:old);
    expect(renew,failure('cloud_invite_reconciliation_required'));
    reserve();
    renew();
    expect(guard.status(12),'dispatch_started');
    expect(guard.renewalStatus(12,old),'dispatch_started');
    db.dispose();
    db=sqlite3.open('${directory.path}/test.sqlite');
    guard=CloudInviteDispatchGuard(db);
    expect(renew,failure('cloud_invite_reconciliation_required'));
    guard.confirm(12,expectedInviteId:old);
    expect(guard.renewalStatus(12,old),'issued');
    expect(guard.status(12),'dispatch_started');
    expect(renew,failure('cloud_invite_reconciliation_required'));
    expect(()=>reserve(),failure('cloud_invite_reconciliation_required'));
  });

}
