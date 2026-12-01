/// Windows-local, fail-closed guard for existing staff cloud invitations.
/// No passwords, PINs, grants, usernames, invite codes or tokens are persisted.
/// A reservation is deliberately not cleared on network failure or restart.
/// Reconciliation/renewal of an existing invite needs a separate reviewed
/// server contract; this guard does not authorize reissue or bypass restore.
library;

import 'package:sqlite3/sqlite3.dart';

import 'sync_outbox.dart';

class CloudInviteGuardException implements Exception {
  const CloudInviteGuardException(this.code);
  final String code;
}

class CloudInviteDispatchGuard {
  CloudInviteDispatchGuard(this.db);
  final Database db;

  String _key(int employeeId) {
    if (employeeId <= 0) {
      throw const CloudInviteGuardException('invalid_employee');
    }
    return 'cloud_staff_invite_v1:$employeeId';
  }

  String? status(int employeeId) => syncStateValue(db, _key(employeeId));

  String _renewalKey(int employeeId, String inviteId) {
    _key(employeeId);
    if (!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(inviteId)) {
      throw const CloudInviteGuardException('cloud_invite_reconciliation_required');
    }
    return 'cloud_staff_renewal_v1:$employeeId:$inviteId';
  }

  String? renewalStatus(int employeeId, String inviteId) =>
      syncStateValue(db, _renewalKey(employeeId, inviteId));

  /// Call after an authenticated agent checkpoint read and fresh owner MFA,
  /// immediately before the invite RPC. The checkpoint is scoped by the
  /// authenticated agent token, not by a caller-supplied restaurant ID.
  /// A single SQLite transaction checks the sync fence and reserves the
  /// employee, including against other connections/aliases.
  void reserve({
    required int employeeId,
    required String authorityEpoch,
    required Map<String, dynamic> checkpoint,
    String? expectedInviteId,
  }) {
    final key = expectedInviteId == null ? _key(employeeId) : _renewalKey(employeeId, expectedInviteId);
    db.execute('BEGIN IMMEDIATE');
    try {
      final epoch = syncStateValue(db, 'authority_epoch');
      final normalized = authorityEpoch.replaceAll('-', '').toLowerCase();
      if (normalized.isEmpty ||
          epoch?.replaceAll('-', '').toLowerCase() != normalized ||
          !outboxEnabled(db) ||
          syncStateValue(db, 'initial_sync_state') != 'active' ||
          syncStateValue(db, 'sync_stopped') == '1' ||
          syncStateValue(db, 'remote_execution_blocked') != null ||
          syncStateValue(db, 'last_sync_error') != null) {
        throw const CloudInviteGuardException('cloud_sync_not_ready');
      }
      final ack = int.tryParse(syncStateValue(db, 'last_acked_seq') ?? '');
      final rev = int.tryParse(syncStateValue(db, 'last_acked_revision') ?? '');
      if (ack == null || rev == null || ack < 0 || rev < 0 ||
          checkpoint['last_acked_seq'] is! int ||
          checkpoint['last_acked_revision'] is! int ||
          checkpoint['last_acked_seq'] != ack ||
          checkpoint['last_acked_revision'] != rev ||
          db.select('SELECT 1 FROM sync_outbox WHERE acked_at IS NULL LIMIT 1').isNotEmpty) {
        throw const CloudInviteGuardException('cloud_sync_not_ready');
      }
      // Renewal is a separate explicit operation against a known generation,
      // never a way to clear or bypass an uncertain first-link reservation.
      if (expectedInviteId != null &&
          !const {'dispatch_started','issued'}.contains(status(employeeId))) {
        throw const CloudInviteGuardException('cloud_invite_reconciliation_required');
      }
      if (syncStateValue(db, key) != null) {
        throw const CloudInviteGuardException('cloud_invite_reconciliation_required');
      }
      // Persist before the first network byte. A crash before/after dispatch
      // is intentionally indistinguishable and cannot trigger a blind retry.
      db.execute('INSERT INTO sync_state(key,value) VALUES(?,?)',
        [key, 'dispatch_started']);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Call only for a fully validated receipt. No secret or receipt body is
  /// stored. Even a confirmed invitation may not be silently reissued.
  void confirm(int employeeId, {String? expectedInviteId}) {
    final key = expectedInviteId == null ? _key(employeeId) : _renewalKey(employeeId, expectedInviteId);
    db.execute('UPDATE sync_state SET value=? WHERE key=? AND value=?',
      ['issued', key, 'dispatch_started']);
    if (db.updatedRows != 1) {
      throw const CloudInviteGuardException('cloud_invite_reconciliation_required');
    }
  }
}
