/// One-time, authorized provisioning of the Windows cloud agent credentials
/// (owner decision 2026-11-29).
///
/// This is an INSTALLATION-TIME step, not a login screen of the POS: the POS
/// itself uses only its local 4-digit PIN. During setup the owner (with MFA)
/// authorizes this PC once; afterwards the POS holds only a scoped, revocable
/// agent token in current-user DPAPI and the first-sync button needs no
/// further approval.
///
/// Flow (all HTTPS, publishable key only — no privileged key ships here):
///   setup bundle (restaurant, authority epoch, single-use bootstrap ticket,
///   issued by the trusted channel: supabase/provisioning/issue_setup_bundle.sql)
///   → owner password sign-in → TOTP MFA (aal2)
///   → nohut_register_windows_device (ticket)
///   → WindowsAgentSetup.enrollOrRotate (existing, durable, retry-safe)
///   → sign out. Passwords, codes, access and refresh tokens are never
///   stored or logged; only the agent credentials reach the DPAPI vault.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'order_sync_identity.dart' show newSyncUuid;
import 'supabase_agent_transport.dart';
import 'sync_worker.dart';
import 'windows_agent_setup.dart';

class ProvisioningException implements Exception {
  const ProvisioningException(this.code);
  final String code;
  @override
  String toString() => 'Provisioning: $code';
}

/// Human-readable Turkish message for a [ProvisioningException] code.
String provisioningMessage(Object e) {
  if (e is ProvisioningException) {
    return switch (e.code) {
      'bundle_invalid' => 'Kurulum paketi geçersiz. Paketi eksiksiz yapıştırın.',
      'credentials_rejected' => 'Kullanıcı adı veya şifre hatalı.',
      'mfa_not_enrolled' => 'Bu hesapta doğrulama uygulaması (MFA) kurulu değil.',
      'mfa_enrollment_failed' => 'Bulut doğrulama kurulamadı. Hesap ayarlarını kontrol edin.',
      'mfa_enrollment_cancelled' => 'Bulut doğrulama kurulumu iptal edildi.',
      'project_not_configured' => 'Bu sürümde güvenilir bulut adresi yapılandırılmamış.',
      'mfa_rejected' => 'Doğrulama kodu hatalı veya süresi dolmuş.',
      'not_owner_or_mfa' => 'Bu işlem yalnızca MFA ile giriş yapmış işletme sahibi tarafından yapılabilir.',
      'ticket_rejected' => 'Kurulum paketinin süresi dolmuş veya daha önce kullanılmış. Yeni paket alın.',
      'restaurant_mismatch' => 'Hesap bu kurulum paketindeki işletmeye ait değil.',
      'network' => 'İnternet bağlantısı yok veya sunucuya ulaşılamadı. Tekrar deneyin.',
      _ => 'Kurulum tamamlanamadı (${e.code}).',
    };
  }
  if (e is SyncNetworkException) return provisioningMessage(const ProvisioningException('network'));
  if (e is AgentTransportException) return 'Kurulum tamamlanamadı (${e.code}).';
  return 'Kurulum tamamlanamadı.';
}

/// What the trusted channel gives the owner once (JSON, single use). The
/// project URL and PUBLISHABLE key are public values the application already
/// knows; a bundle may carry them too (`url`, `key`) to override the defaults.
class SetupBundle {
  const SetupBundle({required this.url, required this.publishableKey, required this.restaurantId, required this.authorityEpoch, required this.ticket});
  final Uri url;
  final String publishableKey, restaurantId, authorityEpoch, ticket;

  static final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

  factory SetupBundle.parse(String text, {String? defaultUrl, String? defaultKey, bool allowLoopbackHttpForTests = false}) {
    try {
      final m = jsonDecode(text.trim());
      if (m is! Map || m['v'] != 1) throw const FormatException();
      final url = Uri.parse((m['url'] ?? defaultUrl) as String);
      final key = (m['key'] ?? defaultKey) as String, restaurant = m['restaurant'] as String;
      final epoch = m['epoch'] as String, ticket = m['ticket'] as String;
      final local = allowLoopbackHttpForTests && url.scheme == 'http' && {'127.0.0.1', '::1'}.contains(url.host);
      if ((!local && url.scheme != 'https') || url.userInfo.isNotEmpty || url.hasQuery || url.hasFragment ||
          (url.path.isNotEmpty && url.path != '/') || url.host.isEmpty ||
          !SupabaseAgentTransport.isPublishableKey(key) || !_uuid.hasMatch(restaurant) || !_uuid.hasMatch(epoch) ||
          !RegExp(r'^[A-Za-z0-9_-]{20,64}$').hasMatch(ticket)) {
        throw const FormatException();
      }
      return SetupBundle(url: url, publishableKey: key, restaurantId: restaurant, authorityEpoch: epoch, ticket: ticket);
    } on Object catch (_) {
      throw const ProvisioningException('bundle_invalid');
    }
  }
}

/// Where the half-finished registration (device id) survives a restart, so a
/// retry after a network failure reuses the same Windows device id.
abstract interface class ProvisioningState {
  Future<String?> deviceId();
  Future<void> saveDeviceId(String id);
}

class AgentProvisioner {
  AgentProvisioner({
    required this.secrets,
    required this.state,
    this.allowLoopbackHttpForTests = false,
    HttpClient? client,
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? HttpClient();

  final AgentSetupSecrets secrets;
  final ProvisioningState state;
  final bool allowLoopbackHttpForTests;
  final HttpClient _client;
  final Duration timeout;

  void close() => _client.close(force: true);

  Future<Map<String, dynamic>> _json(Uri url, String method, {Map<String, String> headers = const {}, Object? body}) async {
    HttpClientRequest? request;
    try {
      return await (() async {
        request = await _client.openUrl(method, url);
        request!.followRedirects = false;
        headers.forEach(request!.headers.set);
        request!.headers.contentType = ContentType.json;
        if (body != null) request!.write(jsonEncode(body));
        final response = await request!.close();
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 262144) throw const ProvisioningException('response_too_large');
          bytes.addAll(chunk);
        }
        if (response.statusCode >= 500 || response.statusCode == 429) throw const ProvisioningException('network');
        Object? decoded;
        try {
          decoded = bytes.isEmpty ? <String, dynamic>{} : jsonDecode(utf8.decode(bytes));
        } on FormatException {
          decoded = <String, dynamic>{};
        }
        final map = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{'_list': decoded};
        map['_status'] = response.statusCode;
        return map;
      })().timeout(timeout);
    } on TimeoutException {
      request?.abort();
      throw const ProvisioningException('network');
    } on IOException {
      throw const ProvisioningException('network');
    }
  }

  static String? _jwtClaim(String jwt, String name) {
    try {
      final p = jwt.split('.');
      final m = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(p[1])))) as Map;
      return m[name]?.toString();
    } on Object catch (_) {
      return null;
    }
  }

  /// Enroll TOTP on the existing provider account before issuing a bootstrap
  /// ticket (the ticket requires verified MFA). No owner role, device or
  /// agent is created here. Only the trusted build-configured project is used.
  /// Returns false if a verified factor already exists, true if newly verified.
  Future<bool> enrollOwnerTotp({
    required Uri base,
    required String publishableKey,
    required String email,
    required String password,
    required Future<String?> Function(String uri) promptCode,
  }) async {
    final local = allowLoopbackHttpForTests && base.scheme == 'http' &&
        {'127.0.0.1', '::1'}.contains(base.host);
    if ((!local && base.scheme != 'https') || base.host.isEmpty ||
        base.userInfo.isNotEmpty || base.hasQuery || base.hasFragment ||
        (base.path.isNotEmpty && base.path != '/') ||
        !SupabaseAgentTransport.isPublishableKey(publishableKey)) {
      throw const ProvisioningException('project_not_configured');
    }
    if (email.trim().isEmpty || password.isEmpty) {
      throw const ProvisioningException('credentials_rejected');
    }
    final key = {'apikey': publishableKey};
    final login = await _json(base.replace(path: '/auth/v1/token',
        queryParameters: {'grant_type': 'password'}), 'POST',
        headers: key, body: {'email': email.trim(), 'password': password});
    final initial = login['access_token'];
    if (login['_status'] != 200 || initial is! String) {
      throw const ProvisioningException('credentials_rejected');
    }
    String access = initial;
    Map<String, String> auth() => {...key, 'Authorization': 'Bearer $access'};
    try {
      final user = await _json(base.replace(path: '/auth/v1/user'), 'GET', headers: auth());
      if (user['_status'] != 200) throw const ProvisioningException('credentials_rejected');
      final factors = user['factors'];
      if (factors is List && factors.whereType<Map>().any((f) =>
          f['factor_type'] == 'totp' && f['status'] == 'verified')) return false;
      final enrolled = await _json(base.replace(path: '/auth/v1/factors'), 'POST',
          headers: auth(), body: {'factor_type': 'totp', 'friendly_name': 'Nohut POS Cloud'});
      final id = enrolled['id'], totp = enrolled['totp'];
      final uri = totp is Map ? totp['uri'] : null;
      if (enrolled['_status'] != 200 && enrolled['_status'] != 201 ||
          id is! String || !RegExp(r'^[A-Za-z0-9_-]{1,80} Throws [ProvisioningException] with a
  /// stable code; nothing sensitive is ever included in an exception.
  Future<AgentCredentials> provision({
    required SetupBundle bundle,
    required String email,
    required String password,
    required String totpCode,
  }) async {
    final base = bundle.url;
    final key = {'apikey': bundle.publishableKey};
    if (!RegExp(r'^[0-9]{6}$').hasMatch(totpCode.trim())) throw const ProvisioningException('mfa_rejected');
    if (email.trim().isEmpty || password.isEmpty) throw const ProvisioningException('credentials_rejected');

    // 1. Password sign-in (aal1).
    final login = await _json(base.replace(path: '/auth/v1/token', queryParameters: {'grant_type': 'password'}), 'POST',
        headers: key, body: {'email': email.trim(), 'password': password});
    var access = login['access_token'];
    if (login['_status'] != 200 || access is! String) throw const ProvisioningException('credentials_rejected');

    try {
      // 2. TOTP step-up (aal2).
      final factors = (login['user'] is Map ? (login['user'] as Map)['factors'] : null);
      final factor = factors is List
          ? factors.whereType<Map>().where((f) => f['factor_type'] == 'totp' && f['status'] == 'verified').firstOrNull
          : null;
      if (factor == null) throw const ProvisioningException('mfa_not_enrolled');
      final auth = {...key, 'Authorization': 'Bearer $access'};
      final challenge = await _json(base.replace(path: '/auth/v1/factors/${factor['id']}/challenge'), 'POST', headers: auth, body: {});
      if (challenge['_status'] != 200 || challenge['id'] is! String) throw const ProvisioningException('mfa_rejected');
      final verified = await _json(base.replace(path: '/auth/v1/factors/${factor['id']}/verify'), 'POST',
          headers: auth, body: {'challenge_id': challenge['id'], 'code': totpCode.trim()});
      final stepped = verified['access_token'];
      if (verified['_status'] != 200 || stepped is! String || _jwtClaim(stepped, 'aal') != 'aal2') {
        throw const ProvisioningException('mfa_rejected');
      }
      access = stepped;

      // 3. Register this PC with the single-use ticket (idempotent device id).
      var device = await state.deviceId();
      if (device == null) {
        device = newSyncUuid();
        await state.saveDeviceId(device);
      }
      Future<Map<String, dynamic>> rpc(String name, Map<String, Object?> args) =>
          _json(base.replace(path: '/rest/v1/rpc/$name'), 'POST', headers: {...key, 'Authorization': 'Bearer $access'}, body: args);

      var session = await rpc('nohut_windows_owner_session', {'p_device_id': device});
      if (session['status'] != 'ok') {
        // Not registered yet (or a lost registration ACK): register, then re-check.
        final reg = await rpc('nohut_register_windows_device', {'p_device_id': device, 'p_label': 'Nohut POS Windows', 'p_ticket': bundle.ticket});
        if (reg['_status'] != 200 && reg['_status'] != 204) {
          final again = await rpc('nohut_windows_owner_session', {'p_device_id': device});
          if (again['status'] != 'ok') throw const ProvisioningException('ticket_rejected');
        }
        session = await rpc('nohut_windows_owner_session', {'p_device_id': device});
      }
      if (session['status'] == 'forbidden' || session['status'] == 'mfa_required') throw const ProvisioningException('not_owner_or_mfa');
      if (session['status'] != 'ok') throw const ProvisioningException('ticket_rejected');
      if (session['restaurant_id'] != bundle.restaurantId) throw const ProvisioningException('restaurant_mismatch');
      final version = session['permission_version'];
      if (version is! int) throw const ProvisioningException('credentials_rejected');

      // 4. Enroll the scoped agent (durable pending request; retry-safe).
      final token = access;
      final setup = WindowsAgentSetup(
        url: bundle.url,
        publishableKey: bundle.publishableKey,
        deviceId: device,
        restaurantId: bundle.restaurantId,
        authorityEpoch: bundle.authorityEpoch,
        accessToken: () async => token,
        secrets: secrets,
        allowLoopbackHttpForTests: allowLoopbackHttpForTests,
        client: _client,
        timeout: timeout,
      );
      return await setup.enrollOrRotate(permissionVersion: version);
    } finally {
      // 5. The owner's session is only needed for setup.
      try {
        await _json(base.replace(path: '/auth/v1/logout', queryParameters: {'scope': 'local'}), 'POST',
            headers: {...key, 'Authorization': 'Bearer $access'}, body: {});
      } on Object catch (_) {}
      access = '';
    }
  }
}
).hasMatch(id) ||
          uri is! String || !uri.startsWith('otpauth://totp/')) {
        throw const ProvisioningException('mfa_enrollment_failed');
      }
      final entered = await promptCode(uri);
      if (entered == null) {
        // Only cancel a factor that this attempt created and never tried to verify.
        try {
          await _json(base.replace(path: '/auth/v1/factors/$id'), 'DELETE', headers: auth());
        } on Object catch (_) {}
        throw const ProvisioningException('mfa_enrollment_cancelled');
      }
      if (!RegExp(r'^[0-9]{6} Throws [ProvisioningException] with a
  /// stable code; nothing sensitive is ever included in an exception.
  Future<AgentCredentials> provision({
    required SetupBundle bundle,
    required String email,
    required String password,
    required String totpCode,
  }) async {
    final base = bundle.url;
    final key = {'apikey': bundle.publishableKey};
    if (!RegExp(r'^[0-9]{6}$').hasMatch(totpCode.trim())) throw const ProvisioningException('mfa_rejected');
    if (email.trim().isEmpty || password.isEmpty) throw const ProvisioningException('credentials_rejected');

    // 1. Password sign-in (aal1).
    final login = await _json(base.replace(path: '/auth/v1/token', queryParameters: {'grant_type': 'password'}), 'POST',
        headers: key, body: {'email': email.trim(), 'password': password});
    var access = login['access_token'];
    if (login['_status'] != 200 || access is! String) throw const ProvisioningException('credentials_rejected');

    try {
      // 2. TOTP step-up (aal2).
      final factors = (login['user'] is Map ? (login['user'] as Map)['factors'] : null);
      final factor = factors is List
          ? factors.whereType<Map>().where((f) => f['factor_type'] == 'totp' && f['status'] == 'verified').firstOrNull
          : null;
      if (factor == null) throw const ProvisioningException('mfa_not_enrolled');
      final auth = {...key, 'Authorization': 'Bearer $access'};
      final challenge = await _json(base.replace(path: '/auth/v1/factors/${factor['id']}/challenge'), 'POST', headers: auth, body: {});
      if (challenge['_status'] != 200 || challenge['id'] is! String) throw const ProvisioningException('mfa_rejected');
      final verified = await _json(base.replace(path: '/auth/v1/factors/${factor['id']}/verify'), 'POST',
          headers: auth, body: {'challenge_id': challenge['id'], 'code': totpCode.trim()});
      final stepped = verified['access_token'];
      if (verified['_status'] != 200 || stepped is! String || _jwtClaim(stepped, 'aal') != 'aal2') {
        throw const ProvisioningException('mfa_rejected');
      }
      access = stepped;

      // 3. Register this PC with the single-use ticket (idempotent device id).
      var device = await state.deviceId();
      if (device == null) {
        device = newSyncUuid();
        await state.saveDeviceId(device);
      }
      Future<Map<String, dynamic>> rpc(String name, Map<String, Object?> args) =>
          _json(base.replace(path: '/rest/v1/rpc/$name'), 'POST', headers: {...key, 'Authorization': 'Bearer $access'}, body: args);

      var session = await rpc('nohut_windows_owner_session', {'p_device_id': device});
      if (session['status'] != 'ok') {
        // Not registered yet (or a lost registration ACK): register, then re-check.
        final reg = await rpc('nohut_register_windows_device', {'p_device_id': device, 'p_label': 'Nohut POS Windows', 'p_ticket': bundle.ticket});
        if (reg['_status'] != 200 && reg['_status'] != 204) {
          final again = await rpc('nohut_windows_owner_session', {'p_device_id': device});
          if (again['status'] != 'ok') throw const ProvisioningException('ticket_rejected');
        }
        session = await rpc('nohut_windows_owner_session', {'p_device_id': device});
      }
      if (session['status'] == 'forbidden' || session['status'] == 'mfa_required') throw const ProvisioningException('not_owner_or_mfa');
      if (session['status'] != 'ok') throw const ProvisioningException('ticket_rejected');
      if (session['restaurant_id'] != bundle.restaurantId) throw const ProvisioningException('restaurant_mismatch');
      final version = session['permission_version'];
      if (version is! int) throw const ProvisioningException('credentials_rejected');

      // 4. Enroll the scoped agent (durable pending request; retry-safe).
      final token = access;
      final setup = WindowsAgentSetup(
        url: bundle.url,
        publishableKey: bundle.publishableKey,
        deviceId: device,
        restaurantId: bundle.restaurantId,
        authorityEpoch: bundle.authorityEpoch,
        accessToken: () async => token,
        secrets: secrets,
        allowLoopbackHttpForTests: allowLoopbackHttpForTests,
        client: _client,
        timeout: timeout,
      );
      return await setup.enrollOrRotate(permissionVersion: version);
    } finally {
      // 5. The owner's session is only needed for setup.
      try {
        await _json(base.replace(path: '/auth/v1/logout', queryParameters: {'scope': 'local'}), 'POST',
            headers: {...key, 'Authorization': 'Bearer $access'}, body: {});
      } on Object catch (_) {}
      access = '';
    }
  }
}
).hasMatch(entered.trim())) {
        throw const ProvisioningException('mfa_rejected');
      }
      final challenge = await _json(base.replace(path: '/auth/v1/factors/$id/challenge'),
          'POST', headers: auth(), body: {});
      if (challenge['_status'] != 200 || challenge['id'] is! String) {
        throw const ProvisioningException('mfa_rejected');
      }
      final verified = await _json(base.replace(path: '/auth/v1/factors/$id/verify'),
          'POST', headers: auth(), body: {'challenge_id': challenge['id'], 'code': entered.trim()});
      final stepped = verified['access_token'];
      if (verified['_status'] != 200 || stepped is! String || _jwtClaim(stepped, 'aal') != 'aal2') {
        throw const ProvisioningException('mfa_rejected');
      }
      access = stepped;
      return true;
    } finally {
      try {
        await _json(base.replace(path: '/auth/v1/logout', queryParameters: {'scope': 'local'}),
            'POST', headers: auth(), body: {});
      } on Object catch (_) {}
      access = '';
    }
  }

  /// Runs the whole one-time setup. Throws [ProvisioningException] with a
  /// stable code; nothing sensitive is ever included in an exception.
  Future<AgentCredentials> provision({
    required SetupBundle bundle,
    required String email,
    required String password,
    required String totpCode,
  }) async {
    final base = bundle.url;
    final key = {'apikey': bundle.publishableKey};
    if (!RegExp(r'^[0-9]{6}$').hasMatch(totpCode.trim())) throw const ProvisioningException('mfa_rejected');
    if (email.trim().isEmpty || password.isEmpty) throw const ProvisioningException('credentials_rejected');

    // 1. Password sign-in (aal1).
    final login = await _json(base.replace(path: '/auth/v1/token', queryParameters: {'grant_type': 'password'}), 'POST',
        headers: key, body: {'email': email.trim(), 'password': password});
    var access = login['access_token'];
    if (login['_status'] != 200 || access is! String) throw const ProvisioningException('credentials_rejected');

    try {
      // 2. TOTP step-up (aal2).
      final factors = (login['user'] is Map ? (login['user'] as Map)['factors'] : null);
      final factor = factors is List
          ? factors.whereType<Map>().where((f) => f['factor_type'] == 'totp' && f['status'] == 'verified').firstOrNull
          : null;
      if (factor == null) throw const ProvisioningException('mfa_not_enrolled');
      final auth = {...key, 'Authorization': 'Bearer $access'};
      final challenge = await _json(base.replace(path: '/auth/v1/factors/${factor['id']}/challenge'), 'POST', headers: auth, body: {});
      if (challenge['_status'] != 200 || challenge['id'] is! String) throw const ProvisioningException('mfa_rejected');
      final verified = await _json(base.replace(path: '/auth/v1/factors/${factor['id']}/verify'), 'POST',
          headers: auth, body: {'challenge_id': challenge['id'], 'code': totpCode.trim()});
      final stepped = verified['access_token'];
      if (verified['_status'] != 200 || stepped is! String || _jwtClaim(stepped, 'aal') != 'aal2') {
        throw const ProvisioningException('mfa_rejected');
      }
      access = stepped;

      // 3. Register this PC with the single-use ticket (idempotent device id).
      var device = await state.deviceId();
      if (device == null) {
        device = newSyncUuid();
        await state.saveDeviceId(device);
      }
      Future<Map<String, dynamic>> rpc(String name, Map<String, Object?> args) =>
          _json(base.replace(path: '/rest/v1/rpc/$name'), 'POST', headers: {...key, 'Authorization': 'Bearer $access'}, body: args);

      var session = await rpc('nohut_windows_owner_session', {'p_device_id': device});
      if (session['status'] != 'ok') {
        // Not registered yet (or a lost registration ACK): register, then re-check.
        final reg = await rpc('nohut_register_windows_device', {'p_device_id': device, 'p_label': 'Nohut POS Windows', 'p_ticket': bundle.ticket});
        if (reg['_status'] != 200 && reg['_status'] != 204) {
          final again = await rpc('nohut_windows_owner_session', {'p_device_id': device});
          if (again['status'] != 'ok') throw const ProvisioningException('ticket_rejected');
        }
        session = await rpc('nohut_windows_owner_session', {'p_device_id': device});
      }
      if (session['status'] == 'forbidden' || session['status'] == 'mfa_required') throw const ProvisioningException('not_owner_or_mfa');
      if (session['status'] != 'ok') throw const ProvisioningException('ticket_rejected');
      if (session['restaurant_id'] != bundle.restaurantId) throw const ProvisioningException('restaurant_mismatch');
      final version = session['permission_version'];
      if (version is! int) throw const ProvisioningException('credentials_rejected');

      // 4. Enroll the scoped agent (durable pending request; retry-safe).
      final token = access;
      final setup = WindowsAgentSetup(
        url: bundle.url,
        publishableKey: bundle.publishableKey,
        deviceId: device,
        restaurantId: bundle.restaurantId,
        authorityEpoch: bundle.authorityEpoch,
        accessToken: () async => token,
        secrets: secrets,
        allowLoopbackHttpForTests: allowLoopbackHttpForTests,
        client: _client,
        timeout: timeout,
      );
      return await setup.enrollOrRotate(permissionVersion: version);
    } finally {
      // 5. The owner's session is only needed for setup.
      try {
        await _json(base.replace(path: '/auth/v1/logout', queryParameters: {'scope': 'local'}), 'POST',
            headers: {...key, 'Authorization': 'Bearer $access'}, body: {});
      } on Object catch (_) {}
      access = '';
    }
  }
}
