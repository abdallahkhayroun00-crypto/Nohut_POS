/// Windows-only scoped Supabase transport. Business writes still execute
/// locally; these RPCs upload projections and exchange command envelopes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'remote_commands.dart';
import 'sync_worker.dart';
import 'windows_vault.dart';

class AgentCredentials {
  AgentCredentials({required this.url, required this.publishableKey,
    required this.token, required this.restaurantId, required this.authorityEpoch});
  final Uri url;
  final String publishableKey, token, restaurantId, authorityEpoch;

  static Future<AgentCredentials?> load(WindowsVault vault) async {
    final fields = await vault.load();
    if (fields == null) return null;
    if(fields['revoked']==true||fields['token']==null)return null;
    return AgentCredentials(url: Uri.parse(fields['url'] as String),
      publishableKey: fields['publishableKey'] as String, token: fields['token'] as String,
      restaurantId: fields['restaurantId'] as String, authorityEpoch: fields['authorityEpoch'] as String);
  }

  Future<void> save(WindowsVault vault) => vault.save({
    'url': url.toString(), 'publishableKey': publishableKey, 'token': token,
    'restaurantId': restaurantId, 'authorityEpoch': authorityEpoch,
  });
}

class AgentTransportException extends SyncRejectedException {
  const AgentTransportException(super.code);
  @override
  String toString() => 'Cloud agent: $code';
}

class SupabaseAgentTransport implements SyncTransport, CommandTransport {
  SupabaseAgentTransport(this.credentials, {HttpClient? client, DateTime Function()? clock,
    this.timeout = const Duration(seconds: 20), bool allowLoopbackHttpForTests = false})
    : _client = client ?? HttpClient(), _clock = clock ?? (() => DateTime.now().toUtc()) {
    final url = credentials.url;
    final localTest = allowLoopbackHttpForTests && url.scheme == 'http' &&
        {'127.0.0.1', '::1'}.contains(url.host);
    if ((!localTest && url.scheme != 'https') || url.userInfo.isNotEmpty ||
        url.hasQuery || url.hasFragment || (url.path.isNotEmpty && url.path != '/') ||
        url.host.isEmpty || !RegExp(r'^[0-9a-f]{64}$').hasMatch(credentials.token) ||
        !isPublishableKey(credentials.publishableKey)) {
      throw const AgentTransportException('invalid_configuration');
    }
  }
  final AgentCredentials credentials;
  final HttpClient _client;
  final DateTime Function() _clock;
  final Duration timeout;

  static bool isPublishableKey(String key) {
    if (key.startsWith('sb_publishable_')) return key.length > 20;
    try {
      final parts = key.split('.');
      return parts.length == 3 &&
          (jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map)['role'] == 'anon';
    } catch (_) {
      return false;
    }
  }

  /// Promotion carries a function-level 15s statement_timeout (migration
  /// 20261130135930, hoisted by PostgREST); the client waits a little longer
  /// so a call that commits near the limit is not reported as lost.
  static const _longRpcs = {
    'nohut_agent_promote_initial_sync_chunk': Duration(seconds: 25),
  };

  Future<Object?> _rpc(String method, Map<String, Object?> args) async {
    final limit = _longRpcs[method] ?? timeout;
    HttpClientRequest? request;
    try {
      return await (() async {
        request = await _client.postUrl(credentials.url.replace(path: '/rest/v1/rpc/$method'));
        request!.followRedirects = false;
        request!.headers.set('apikey', credentials.publishableKey);
        request!.headers.contentType = ContentType.json;
        request!.write(jsonEncode({'p_token': credentials.token, ...args}));
        final response = await request!.close();
        if (response.statusCode == 429 || response.statusCode >= 500) {
          await response.drain<void>();
          throw const SyncNetworkException('Cloud temporarily unavailable');
        }
        if (response.statusCode != 200) {
          // PostgREST uses HTTP 403 for SQLSTATE 42501, including a migration
          // collision. Only translate this exact known refusal; do not expose
          // server messages, SQL details or arbitrary response bodies.
          if (method == 'nohut_agent_begin_initial_sync' && response.statusCode == 403) {
            final bytes = <int>[];
            await for (final chunk in response) {
              if (bytes.length + chunk.length > 16384) {
                throw const AgentTransportException('authentication_denied');
              }
              bytes.addAll(chunk);
            }
            try {
              final error = jsonDecode(utf8.decode(bytes));
              if (error is Map && error['code'] == '42501' &&
                  error['message'] == 'migration already in progress or active for epoch') {
                throw const AgentTransportException('remote_migration_conflict');
              }
            } on FormatException {
              // Non-JSON errors retain the generic authentication refusal.
            }
          } else {
            await response.drain<void>();
          }
          throw AgentTransportException(response.statusCode == 401 || response.statusCode == 403
              ? 'authentication_denied' : 'rpc_refused');
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 2 * 1024 * 1024) {
            throw const AgentTransportException('response_too_large');
          }
          bytes.addAll(chunk);
        }
        return jsonDecode(utf8.decode(bytes));
      })().timeout(limit);
    } on TimeoutException {
      request?.abort();
      throw const SyncNetworkException('Cloud request timed out');
    } on IOException {
      request?.abort();
      throw const SyncNetworkException('Cloud connection failed');
    } on FormatException {
      throw const AgentTransportException('invalid_response');
    }
  }

  @override
  Future<IngestResult> ingest(SyncTransaction tx) async {
    if (tx.authorityEpoch != credentials.authorityEpoch.replaceAll('-', '').toLowerCase()) throw const AgentTransportException('authority_mismatch');
    final result = await _rpc('nohut_agent_ingest', {'p_tx': tx.toJson()});
    if (result is! Map || result['acked_through_seq'] is! int) throw const AgentTransportException('invalid_checkpoint');
    final status = switch (result['status']) {
      'accepted' => IngestStatus.accepted, 'duplicate' => IngestStatus.duplicate,
      'conflict' => IngestStatus.conflict, 'gap' => IngestStatus.gap,
      _ => throw const AgentTransportException('invalid_ingest_status'),
    };
    return IngestResult(status, ackedThroughSeq: result['acked_through_seq'] as int);
  }

  Future<Map<String, dynamic>> checkpoint() async {
    final result = await _rpc('nohut_agent_checkpoint', {});
    if (result is! Map || result['last_acked_seq'] is! int || result['last_acked_revision'] is! int) {
      throw const AgentTransportException('invalid_checkpoint');
    }
    return Map<String, dynamic>.from(result);
  }

  /// What the cloud holds beyond the local position (sync_recovery.dart).
  Future<Map<String, dynamic>> recovery(int afterSeq, int afterRevision) async {
    final result = await _rpc('nohut_agent_recovery', {'p_after_seq': afterSeq, 'p_after_revision': afterRevision});
    if (result is! Map) throw const AgentTransportException('invalid_response');
    return Map<String, dynamic>.from(result);
  }

  /// Open purchases the staff paid for the shop, for the Mesai Fişi.
  Future<List<Object?>> staffClaims() async {
    final r = await _rpc('nohut_agent_staff_claims', {});
    if (r is! Map || r['status'] != 'ok' || r['claims'] is! List) throw AgentTransportException('${r is Map ? r['status'] : r}');
    return r['claims'] as List;
  }

  /// Yemeksepeti / Migros reviews heard by the restaurant phone.
  Future<List<Object?>> heardReviews() async {
    final r = await _rpc('nohut_agent_heard_reviews', {});
    if (r is! Map || r['status'] != 'ok' || r['reviews'] is! List) throw AgentTransportException('${r is Map ? r['status'] : r}');
    return r['reviews'] as List;
  }

  @override
  Future<List<CommandClaim>> claim({required int max}) async {
    if (max < 1 || max > 20) throw ArgumentError.value(max, 'max');
    final result = await _rpc('nohut_agent_claim', {'p_max': max});
    if (result is! Map || result['claims'] is! List ||
        result['restaurant_id'] != credentials.restaurantId || result['authority_epoch'] != credentials.authorityEpoch) {
      throw const AgentTransportException('authority_mismatch');
    }
    final serverNow = DateTime.tryParse('${result['server_now']}');
    if (serverNow == null || _clock().difference(serverNow).abs() > const Duration(seconds: 5)) {
      throw const AgentTransportException('clock_skew');
    }
    return [for (final raw in result['claims'] as List) _decodeClaim(raw)];
  }

  CommandClaim _decodeClaim(Object? raw) {
    if (raw is! Map || raw['envelope'] is! Map || raw['lease_generation'] is! int || (raw['lease_generation'] as int) < 1) {
      throw const AgentTransportException('invalid_claim');
    }
    final envelope = Map<String, dynamic>.from(raw['envelope'] as Map);
    final deadline = DateTime.tryParse('${raw['lease_until']}');
    if (deadline == null || envelope['restaurant_id'] != credentials.restaurantId ||
        envelope['authority_epoch'] != credentials.authorityEpoch || envelope['schema_version'] != 1) {
      throw const AgentTransportException('invalid_claim');
    }
    // Conservative margin covers the bounded clock skew accepted above.
    return CommandClaim(envelope: envelope, generation: raw['lease_generation'] as int,
        leaseUntil: deadline.subtract(const Duration(seconds: 5)));
  }

  @override
  Future<bool> validate(CommandClaim claim) async =>
      await _rpc('nohut_agent_validate_claim', _claimArgs(claim)) == true;

  Map<String, Object?> _claimArgs(CommandClaim claim) => {
    'p_request': claim.requestId, 'p_generation': claim.generation,
    'p_envelope_sha256': envelopeSha256(claim.envelope),
  };

  void _requireAck(Object? result) {
    if (result != 'accepted' && result != 'duplicate') throw AgentTransportException('$result');
  }

  @override
  Future<void> complete(CommandClaim claim, Map<String, dynamic> result) async =>
      _requireAck(await _rpc('nohut_agent_complete', {..._claimArgs(claim), 'p_result': result}));

  @override
  Future<void> reportReceipt(String requestId, String fingerprint, Map<String, dynamic> result) async =>
      _requireAck(await _rpc('nohut_agent_report_receipt', {
        'p_request': requestId, 'p_envelope_sha256': fingerprint, 'p_result': result,
      }));

  /// The initial-sync RPCs (`initial_sync_transport.dart`); nothing else.
  Future<Object?> initialSyncRpc(String method, Map<String, Object?> args) {
    const allowed = {
      'nohut_agent_begin_initial_sync', 'nohut_agent_upload_snapshot_batch',
      'nohut_agent_promote_initial_sync_chunk',
      'nohut_agent_activate_initial_sync', 'nohut_agent_abort_initial_sync',
      'nohut_agent_migration_status', 'nohut_agent_recover_unbound_initial_sync',
    };
    if (!allowed.contains(method)) throw ArgumentError.value(method, 'method');
    return _rpc(method, args);
  }

  /// Windows-computed read projections for the apps (sales, team
  /// performance). Server keeps the highest source revision per range.
  Future<String> reportProjection(String method, Map<String, Object?> payload) async {
    const allowed = {'nohut_agent_report_sales_analytics', 'nohut_agent_report_performance',
      'nohut_agent_report_finance_month'};
    if (!allowed.contains(method)) throw ArgumentError.value(method, 'method');
    final r = await _rpc(method, {'p_payload': payload});
    final status = r is Map ? r['status'] : null;
    if (status != 'ok' && status != 'stale_ignored') throw AgentTransportException('$status');
    return '$status';
  }

  /// Owner read model (market_prices / google_profile) for the cloud Yönetici.
  Future<void> reportOwnerProjection(String kind, Map<String, Object?> payload) async {
    if (!const {'market_prices', 'google_profile', 'platform_reviews', 'ordering_menu', 'open_accounts'}.contains(kind)) throw ArgumentError.value(kind, 'kind');
    final r = await _rpc('nohut_agent_report_owner_projection', {'p_kind': kind, 'p_payload': payload});
    if (r is! Map || r['status'] != 'ok') throw AgentTransportException('${r is Map ? r['status'] : r}');
  }

  /// What the staff wrote in Bilgilerim, for the POS screens.
  Future<List<Object?>> staffProfiles() async {
    final r = await _rpc('nohut_agent_staff_profiles', {});
    if (r is! Map || r['status'] != 'ok' || r['profiles'] is! List) throw AgentTransportException('${r is Map ? r['status'] : r}');
    return r['profiles'] as List;
  }

  /// Saves a person's details from the Personel section. `status`: ok,
  /// changed (edited on the phone meanwhile), invalid, invalid_iban, no_account.
  Future<Map<String, dynamic>> saveStaffProfile(int employeeId, Map<String, Object?> profile, {String? expected}) async {
    final r = await _rpc('nohut_agent_staff_profile_save',
        {'p_employee_id': employeeId, 'p_profile': profile, 'p_expected': expected});
    if (r is! Map) throw const AgentTransportException('invalid_response');
    return r.cast<String, dynamic>();
  }

  /// New notification history rows for the phones. Returns how many of them
  /// are queued for push.
  Future<int> reportNotifications(Map<String, Object?> payload) async {
    final r = await _rpc('nohut_agent_report_notifications', {'p_payload': payload});
    if (r is! Map || r['status'] != 'ok') throw AgentTransportException('${r is Map ? r['status'] : r}');
    return r['queued'] is int ? r['queued'] as int : 0;
  }

  /// Sends the queued app notifications (Web Push). Best effort.
  Future<void> flushAppPush() => _flush('staff-push', {'token': credentials.token});

  /// One provider card for the Platform kartları view (read-only status; never
  /// a store toggle). Arguments are the RPC's named parameters.
  Future<void> reportPlatformState(Map<String, Object?> args) async {
    final r = await _rpc('nohut_agent_report_platform_state', args);
    if (r is! Map || r['status'] != 'accepted') throw AgentTransportException('${r is Map ? r['status'] : r}');
  }

  /// Website reservation inbox (`pull`, or a staff decision). The answer
  /// carries `status`: ok, conflict, stale, reference or denied.
  Future<Map<String, dynamic>> reservationInbox(Map<String, Object?> payload) async {
    final r = await _rpc('nohut_agent_reservation_inbox', {'p_payload': payload});
    if (r is! Map) throw const AgentTransportException('invalid_response');
    return r.cast<String, dynamic>();
  }

  /// Sends queued guest notifications (Web Push) through the
  /// `reservation-push` function. Best effort: a failure is retried next tick.
  /// Guest notification only the POS knows about (arrived / bill closed).
  Future<String> reservationGuestEvent(Map<String, Object?> payload) async {
    final r = await _rpc('nohut_agent_reservation_guest_event', {'p_payload': payload});
    return '${r is Map ? r['status'] : 'invalid'}';
  }

  /// Mirror of the restaurant-made bookings (see staffReservationMirror).
  Future<String> staffReservations(List<Map<String, Object?>> rows,
      {List<Map<String, Object?>> bills = const []}) async {
    final r = await _rpc('nohut_agent_staff_reservations', {'p_payload': {'rows': rows, 'bills': bills}});
    return '${r is Map ? r['status'] : 'invalid'}';
  }

  Future<void> flushReservationPush() =>
      _flush('reservation-push', {'action': 'flush', 'token': credentials.token});

  Future<void> _flush(String function, Map<String, Object?> body) async {
    HttpClientRequest? request;
    try {
      request = await _client.postUrl(credentials.url.replace(path: '/functions/v1/$function')).timeout(timeout);
      request.followRedirects = false;
      request.headers.set('apikey', credentials.publishableKey);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      await response.drain<void>();
    } on TimeoutException {
      request?.abort();
    } on IOException {
      request?.abort();
    }
  }

  /// Phones waiting for first approval (username + PIN typed on the phone).
  Future<List<Map<String, dynamic>>> linkRequests() async {
    final r = await _rpc('nohut_agent_link_requests', {});
    if (r is! Map || r['status'] != 'ok' || r['requests'] is! List) {
      throw const AgentTransportException('invalid_response');
    }
    return [for (final x in r['requests'] as List) if (x is Map) x.cast<String, dynamic>()];
  }

  /// Approves (with a role and optional POS employee) or rejects one phone.
  Future<String> decideLink(String requestId, {required bool approve, String? role, int? employeeId}) async =>
      '${(await decideLinkDetail(requestId, approve: approve, role: role, employeeId: employeeId))['status']}';

  /// Same, with the full answer: a Yönetici device approval carries the
  /// one-time `code` the POS shows (owner 2026-12-20).
  Future<Map<String, dynamic>> decideLinkDetail(String requestId, {required bool approve, String? role, int? employeeId}) async {
    final r = await _rpc('nohut_agent_decide_link', {
      'p_request_id': requestId, 'p_approve': approve,
      'p_role': role, 'p_pos_employee_id': employeeId,
    });
    return r is Map ? r.cast<String, dynamic>() : const {'status': 'invalid'};
  }

  void close() => _client.close(force: true);
}
