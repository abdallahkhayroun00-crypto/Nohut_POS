/// Candidate owner-only remote Windows adapter. It reuses the existing
/// non-authoritative Yönetici capability, never the primary 'windows' scope.
/// The application remains gated until security and physical acceptance.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'remote_windows_auth.dart';
import 'order_sync_identity.dart' show newSyncUuid;
import 'windows_vault.dart';
import 'test_build.dart';

typedef RemoteJson = Map<String, dynamic>;
typedef RemoteReply = ({int status, Object? data});
typedef RemoteSend = Future<RemoteReply> Function(
    Uri uri, String method, Map<String, String> headers, Object? body);

class RemoteRequestError implements Exception {
  const RemoteRequestError(this.status);
  final int status;
}

Future<RemoteReply> remoteHttpsSend(Uri uri, String method,
    Map<String, String> headers, Object? body) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    return await (() async {
      final req = await client.openUrl(method, uri);
      req.followRedirects = false;
      headers.forEach(req.headers.set);
      if (body != null) req.write(jsonEncode(body));
      final res = await req.close();
      final bytes = <int>[];
      await for (final chunk in res) {
        if (bytes.length + chunk.length > 2 * 1024 * 1024) {
          throw const FormatException('response_too_large');
        }
        bytes.addAll(chunk);
      }
      final raw = utf8.decode(bytes);
      Object? data;
      try { data = raw.isEmpty ? null : jsonDecode(raw); } catch (_) { data = null; }
      return (status: res.statusCode, data: data);
    })().timeout(const Duration(seconds: 25));
  } finally {
    client.close(force: true);
  }
}

abstract interface class RemoteSessionVault {
  Future<RemoteJson?> load();
  Future<void> save(RemoteJson data);
  Future<void> clear();
}

class DpapiRemoteSessionVault implements RemoteSessionVault {
  DpapiRemoteSessionVault(this.vault);
  final WindowsVault vault;
  @override
  Future<RemoteJson?> load() => vault.load();
  @override
  Future<void> save(RemoteJson data) => vault.save(data);
  @override
  Future<void> clear() => vault.clear();
}

/// No password, TOTP, PIN or access token is persisted. A refresh token is
/// kept only in a separate current-Windows-user DPAPI vault.
class RemoteWindowsSupabase implements RemoteWindowsAuth, RemotePinRecovery, RememberedWindowsAuth {
  RemoteWindowsSupabase({required this.base, required this.publicKey,
    required this.vault, RemoteSend? send, String Function()? uuid,
    this.allowCommands = false})
      : _send = send ?? remoteHttpsSend, _uuid = uuid ?? newSyncUuid {
    if (!RegExp(r'^https://[a-z0-9-]+\.supabase\.co$').hasMatch(base.toString()) ||
        !isPublicKey(publicKey)) throw const FormatException('invalid_configuration');
  }

  final Uri base;
  final String publicKey;
  final RemoteSessionVault vault;
  final bool allowCommands;
  final RemoteSend _send;
  final String Function() _uuid;
  static const client = 'yonetici';
  static final _idPattern = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
  String? _identifier, _pendingPin, _access, _device;
  RemoteJson? _session;
  DateTime? _challengeUntil;
  String? _recoveryDevice;

  static bool isPublicKey(String key) {
    if (key.startsWith('sb_publishable_')) return key.length > 20;
    try {
      final parts = key.split('.');
      return parts.length == 3 &&
        (jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map)['role'] == 'anon';
    } catch (_) { return false; }
  }

  static String _norm(String v) => v.trim().toLowerCase();
  static RemoteJson _map(Object? v) {
    if (v is! Map) throw const FormatException('invalid_response');
    return Map<String, dynamic>.from(v);
  }

  Future<Object?> _call(String path, {String method = 'POST', String? bearer,
      Map<String, String>? query, Object? body}) async {
    final res = await _send(base.replace(path: path, queryParameters: query), method,
      {'apikey': publicKey, 'Content-Type': 'application/json',
       if (bearer != null) 'Authorization': 'Bearer $bearer'}, body);
    if (res.status < 200 || res.status >= 300) throw RemoteRequestError(res.status);
    return res.data;
  }

  Future<Object?> _rpc(String fn, RemoteJson args, String bearer) =>
      _call('/rest/v1/rpc/$fn', bearer: bearer, body: args);

  Future<RemoteJson> _who(String access, String device) async {
    final w = _map(await _rpc('nohut_whoami',
      {'p_device_id': device, 'p_client': client}, access));
    if (w['status'] != 'ok' || w['is_owner'] != true ||
        w['mfa'] != true || w['permission_version'] is! int ||
        w['grants'] is! List) throw const RemoteRequestError(403);
    return w;
  }

  RemoteLoginResult _challenge(String identifier, String pin) {
    _identifier = identifier;
    _pendingPin = pin;
    _challengeUntil = DateTime.now().add(const Duration(minutes: 3));
    return const RemoteLoginResult(RemoteLoginStatus.verificationRequired,
      verification: RemoteVerificationKind.ownerTotp);
  }

  void _clearAccess() { _access = null; _device = null; _session = null; }
  void _clearChallenge() { _identifier = null; _pendingPin = null; _challengeUntil = null; _recoveryDevice = null; }
  static const _refused = RemoteLoginResult(RemoteLoginStatus.refused);
  static const _unavailable = RemoteLoginResult(RemoteLoginStatus.unavailable);
  static const _ok = RemoteLoginResult(RemoteLoginStatus.authenticated);

  @override
  Future<RemoteLoginResult> login(String identifier, String pin) =>
      _login(identifier, pin);

  /// PIN-only re-entry for an already enrolled Windows device. An absent or
  /// invalid vault never enrolls a new device or grants access. The server
  /// still verifies the live session, owner permissions and device PIN.
  @override
  Future<RemoteLoginResult> resumeWithPin(String pin) => _login(null, pin);

  @override
  Future<String?> rememberedUsername() async {
    final saved = await vault.load();
    if (saved == null) return null;
    final id = saved['device'], refresh = saved['refresh'],
        username = saved['username'];
    if (id is! String || !_idPattern.hasMatch(id) ||
        refresh is! String || refresh.isEmpty ||
        username is! String || !validRemoteIdentifier(username)) {
      throw const FormatException('invalid_saved_device');
    }
    return username;
  }

  Future<RemoteLoginResult> _login(String? identifier, String pin) async {
    _clearAccess();
    _clearChallenge();
    if ((identifier != null && !validRemoteIdentifier(identifier)) ||
        !validRemotePin(pin)) return _refused;
    try {
      final saved = await vault.load();
      if (saved == null) {
        return identifier == null ? _refused : _challenge(identifier, pin);
      }
      final id = saved['device'], refresh = saved['refresh'],
          username = saved['username'];
      if (id is! String || !_idPattern.hasMatch(id) || refresh is! String ||
          refresh.isEmpty || username is! String ||
          !validRemoteIdentifier(username) ||
          (identifier != null && ![username, saved['email']].any(
            (v) => v is String && _norm(v) == _norm(identifier)))) return _refused;
      final tokens = _map(await _call('/auth/v1/token',
        query: {'grant_type': 'refresh_token'}, body: {'refresh_token': refresh}));
      final access = tokens['access_token'], rotated = tokens['refresh_token'];
      if (access is! String || rotated is! String || access.isEmpty || rotated.isEmpty) {
        throw const FormatException('invalid_token_response');
      }
      // Save rotation even after a wrong PIN; access stays private in this method.
      await vault.save({...saved, 'refresh': rotated});
      final who = await _who(access, id);
      if (who['username'] != saved['username']) throw const RemoteRequestError(403);
      final verdict = await _rpc('nohut_verify_pin',
        {'p_device_id': id, 'p_pin': pin}, access);
      if (verdict == 'wrong') return _refused;
      if (verdict != 'ok') {
        await vault.clear();
        return _refused;
      }
      _session = await _who(access, id);
      if (_session!['has_pin'] != true || who['username'] != _session!['username']) {
        _clearAccess();
        return _refused;
      }
      _access = access;
      _device = id;
      return _ok;
    } on RemoteRequestError catch (e) {
      if (e.status == 401 || e.status == 403) {
        try { await vault.clear(); } catch (_) { return _unavailable; }
        return _refused;
      }
      return _unavailable;
    } catch (_) { return _unavailable; }
  }

  @override
  Future<RemoteLoginResult> recoverPin(String identifier, String newPin,
      String password, String totp, {String? email}) async {
    _clearAccess();
    _clearChallenge();
    if (!validRemoteIdentifier(identifier) || !validNewRemotePin(newPin) ||
        password.isEmpty || !validRemoteTotp(totp)) return _refused;
    try {
      final saved = await vault.load();
      if (saved != null) {
        final id = saved['device'];
        if (id is! String || !_idPattern.hasMatch(id) ||
            ![saved['username'], saved['email']].any(
              (v) => v is String && _norm(v) == _norm(identifier))) return _refused;
        final accountEmail = identifier.contains('@') ? identifier : (email ?? '').trim();
        if (saved['email'] is! String || _norm(saved['email'] as String) != _norm(accountEmail)) {
          return _refused;
        }
        _recoveryDevice = id;
      }
      _challenge(identifier, newPin);
      return await verifyOwner(password, totp, email: email);
    } catch (_) {
      return _unavailable;
    } finally {
      _clearChallenge();
    }
  }

  @override
  Future<RemoteLoginResult> verifyOwner(String password, String totp,
      {String? email}) async {
    final identifier = _identifier, pin = _pendingPin, recoveryDevice = _recoveryDevice;
    if (identifier == null || pin == null ||
        _challengeUntil?.isAfter(DateTime.now()) != true ||
        password.isEmpty || !validRemoteTotp(totp)) {
      _clearChallenge();
      return _refused;
    }
    final accountEmail = identifier.contains('@') ? identifier : (email ?? '').trim();
    if (!accountEmail.contains('@') || !validRemoteIdentifier(accountEmail)) return _refused;
    String? access, registeredDevice;
    try {
      final login = _map(await _call('/auth/v1/token',
        query: {'grant_type': 'password'},
        body: {'email': accountEmail, 'password': password}));
      final initial = login['access_token'];
      if (initial is! String || initial.isEmpty) throw const FormatException('invalid_token');
      access = initial;
      final user = _map(await _call('/auth/v1/user', method: 'GET', bearer: access));
      if (user['email'] is! String || _norm(user['email'] as String) != _norm(accountEmail)) {
        throw const RemoteRequestError(403);
      }
      final factors = user['factors'];
      final verified = factors is List ? factors.whereType<Map>().where((f) =>
          f['factor_type'] == 'totp' && f['status'] == 'verified').firstOrNull : null;
      final factor = verified?['id'];
      if (factor is! String || !_idPattern.hasMatch(factor)) throw const RemoteRequestError(403);
      final challenge = _map(await _call('/auth/v1/factors/$factor/challenge', bearer: access, body: {}));
      final challengeId = challenge['id'];
      if (challengeId is! String || !_idPattern.hasMatch(challengeId)) throw const FormatException('invalid_challenge');
      final mfa = _map(await _call('/auth/v1/factors/$factor/verify', bearer: access,
        body: {'challenge_id': challengeId, 'code': totp}));
      final stepped = mfa['access_token'], refresh = mfa['refresh_token'];
      if (stepped is! String || refresh is! String || stepped.isEmpty || refresh.isEmpty) throw const FormatException('invalid_token');
      access = stepped;
      final device = recoveryDevice ?? _uuid();
      if (!_idPattern.hasMatch(device)) throw const FormatException('invalid_device');
      // This is explicitly the existing non-authoritative manager capability,
      // not a privileged Windows installation or agent enrollment.
      await _rpc('nohut_register_device', {'p_device_id': device, 'p_client': client,
        'p_label': 'Uzak Bilgisayar (Windows)'}, access);
      registeredDevice = device;
      final who = await _who(access, device);
      if (!identifier.contains('@') &&
          (who['username'] is! String || _norm(who['username'] as String) != _norm(identifier))) {
        throw const RemoteRequestError(403);
      }
      await _rpc('nohut_set_pin', {'p_device_id': device, 'p_pin': pin}, access);
      final ready = await _who(access, device);
      if (ready['has_pin'] != true || ready['username'] is! String) throw const RemoteRequestError(403);
      await vault.save({'device': device, 'refresh': refresh,
        'username': ready['username'], 'email': accountEmail});
      _access = access; _device = device; _session = ready;
      _clearChallenge();
      return _ok;
    } on RemoteRequestError catch (e) {
      if (access != null) await _endSession(access, registeredDevice);
      return e.status == 400 || e.status == 401 || e.status == 403 ? _refused : _unavailable;
    } catch (_) {
      if (access != null) await _endSession(access, registeredDevice);
      return _unavailable;
    }
  }

  @override
  Future<RemoteLoginResult> checkDeviceApproval() async => _refused;

  @override
  Future<void> cancel() async {
    final access = _access, device = _device;
    _clearAccess();
    _clearChallenge();
    try { await vault.clear(); } finally {
      if (access != null) await _endSession(access, device);
    }
  }

  Future<void> _endSession(String access, String? device) async {
    if (device != null) {
      try { await _rpc('nohut_logout', {'p_device_id': device}, access); } catch (_) {}
    }
    try { await _call('/auth/v1/logout', bearer: access, query: {'scope': 'local'}, body: {}); } catch (_) {}
  }

  Future<RemoteJson> _authorized(String fn, RemoteJson args,
      {bool permissionVersion = false}) async {
    final access = _access, device = _device;
    if (access == null || device == null || _session == null) throw const RemoteRequestError(401);
    // A remote account response is not the persisted POS state root.
    final liveSession = await _who(access, device);
    _session = liveSession;
    return _map(await _rpc(fn, {'p_device_id': device, 'p_client': client,
      if (permissionVersion) 'p_permission_version': liveSession['permission_version'],
      ...args}, access));
  }

  Future<RemoteJson> overview() async {
    final r = await _authorized('nohut_owner_overview', {'p_day': null});
    if (r['status'] != 'ok') throw const RemoteRequestError(403);
    return _map(r['overview']);
  }

  /// Read existing Windows-computed report projections; no recomputation
  /// or fallback to the broader dashboard permission.
  Future<RemoteJson> teamPerformance(String range) async {
    if (!{'day', 'week', 'month'}.contains(range)) {
      throw const FormatException('invalid_performance_range');
    }
    final result = await _authorized('nohut_team_performance_view',
      {'p_range': range}, permissionVersion: true);
    if (result['status'] != 'ok') throw const RemoteRequestError(403);
    return result;
  }

  Future<RemoteJson> salesAnalytics(String range) async {
    if (!{'today', 'week', 'last4', 'month'}.contains(range)) {
      throw const FormatException('invalid_sales_range');
    }
    final result = await _authorized('nohut_sales_analytics_view',
      {'p_range': range}, permissionVersion: true);
    if (result['status'] != 'ok') throw const RemoteRequestError(403);
    return result;
  }

  /// Existing payroll.view RPC. The server owns week boundaries, historic
  /// rates, payment ledger and financial status; no client recalculation.
  Future<RemoteJson> payrollWeek(String? weekStart) async {
    if (weekStart != null &&
        (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(weekStart) ||
         DateTime.tryParse(weekStart)?.toIso8601String().substring(0, 10) != weekStart)) {
      throw const FormatException('invalid_payroll_week');
    }
    final result = await _authorized('nohut_payroll_week',
      {'p_week_start': weekStart}, permissionVersion: true);
    if (result['ok'] != true) throw const RemoteRequestError(403);
    return result;
  }

  /// Shared planned schedule, with no wage or actual-hours disclosure.
  Future<RemoteJson> teamSchedule(String from, String to) async {
    DateTime? parse(String value) {
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
      final day = DateTime.tryParse(value);
      return day?.toIso8601String().substring(0, 10) == value ? day : null;
    }
    final start = parse(from), end = parse(to);
    if (start == null || end == null || end.isBefore(start) ||
        end.difference(start).inDays > 31) {
      throw const FormatException('invalid_schedule_range');
    }
    final result = await _authorized('nohut_team_schedule',
      {'p_from': from, 'p_to': to}, permissionVersion: true);
    if (result['from'] != from || result['to'] != to ||
        result['plans'] is! List) throw const RemoteRequestError(403);
    return result;
  }

  /// No UI writes enabled yet. Caller must retain requestId after ambiguous
  /// transport outcomes and inspect status; enqueue is never completion.
  Future<RemoteJson> enqueue(String requestId, String action, RemoteJson payload) async {
    if (!allowCommands) throw const FormatException('remote_commands_disabled');
    if (!_idPattern.hasMatch(requestId)) throw const FormatException('invalid_request_id');
    // Explicit allowlist; never accept technical sync/backup/agent operations.
    if (!{'platform_action', 'platform_store_status_set'}.contains(action)) {
      throw const FormatException('unsupported_command');
    }
    return _authorized('nohut_enqueue_command', {'p_request_id': requestId,
      'p_action': action, 'p_payload': payload}, permissionVersion: true);
  }

  Future<RemoteJson> commandStatus(String requestId) async {
    if (!_idPattern.hasMatch(requestId)) throw const FormatException('invalid_request_id');
    return _authorized('nohut_command_status', {'p_request_id': requestId},
      permissionVersion: true);
  }
}

/// Isolated owner read mode, explicitly enabled by the Windows release build.
/// No agent credential or primary database path is read. TEST is always denied.
RemoteWindowsSupabase? configuredRemoteWindowsOwner() {
  const enabled = bool.fromEnvironment('NOHUT_REMOTE_WINDOWS_OWNER', defaultValue: false);
  const url = String.fromEnvironment('NOHUT_SUPABASE_URL');
  const key = String.fromEnvironment('NOHUT_SUPABASE_PUBLISHABLE_KEY');
  if (nohutTestBuild || !enabled || !Platform.isWindows || url.isEmpty || key.isEmpty) return null;
  final root = Platform.environment['APPDATA'];
  if (root == null || root.isEmpty) return null;
  try {
    return RemoteWindowsSupabase(base: Uri.parse(url), publicKey: key,
      allowCommands: false,
      vault: DpapiRemoteSessionVault(WindowsVault(File('$root\\NohutFalafelRemote\\owner-session.dpapi'))));
  } catch (_) { return null; }
}
