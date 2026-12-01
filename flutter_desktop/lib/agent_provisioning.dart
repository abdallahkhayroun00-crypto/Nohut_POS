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

import 'cloud_account_link_plan.dart';
import 'cloud_invite_dispatch_guard.dart';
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
      'mfa_enroll_response_too_large' => 'Bulut QR yanıtı çok büyük; kurulumu tamamlamadan tekrar deneyin.',
      'mfa_pending_enrollment' => 'Yarım kalan bulut doğrulaması var. Yeniden kurulum için onay verin.',
      'response_too_large' => 'Sunucu yanıtı beklenenden büyük. Bulut bağlantısını kontrol edin.',
      'mfa_enrollment_failed' => 'Bulut doğrulama kurulamadı. Hesap ayarlarını kontrol edin.',
      'mfa_enrollment_cancelled' => 'Bulut doğrulama kurulumu iptal edildi.',
      'project_not_configured' => 'Bu sürümde güvenilir bulut adresi yapılandırılmamış.',
      'mfa_rejected' => 'Doğrulama kodu hatalı veya süresi dolmuş.',
      'not_owner_or_mfa' => 'Bu işlem yalnızca MFA ile giriş yapmış işletme sahibi tarafından yapılabilir.',
      'ticket_rejected' => 'Kurulum paketinin süresi dolmuş veya daha önce kullanılmış. Yeni paket alın.',
      'restaurant_mismatch' => 'Hesap bu kurulum paketindeki işletmeye ait değil.',
      'cloud_link_stale' => 'Personel veya yetkiler değişti. Ön kontrolü yeniden yapın.',
      'cloud_sync_not_ready' => 'Bulut senkronizasyonu tamamlanmadan davet oluşturulamaz.',
      'cloud_invite_reconciliation_required' => 'Önceki davet doğrulanmadan yeni davet oluşturulamaz.',
      'cloud_invite_refused' => 'Bulut daveti reddedildi. Yerel hesap değişmedi.',
      'cloud_invite_outcome_unknown' => 'Davet sonucu doğrulanamadı. Yeniden oluşturmadan önce bulut durumunu kontrol edin.',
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

  Future<Map<String, dynamic>> _json(Uri url, String method, {Map<String, String> headers = const {}, Object? body, int maxResponseBytes = 262144, String oversizedCode = 'response_too_large'}) async {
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
          if (bytes.length + chunk.length > maxResponseBytes) {
            throw ProvisioningException(oversizedCode);
          }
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
    Future<bool> Function()? confirmRestartPending,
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
      // A previous interrupted enrollment may have created an unverified
      // factor even though its large QR response never reached the screen.
      // Restart only our exact named, unverified TOTP with owner consent.
      // Never remove verified or unrelated factors.
      if (factors is List) {
        final pending = factors.whereType<Map>().where((f) =>
          f['factor_type'] == 'totp' && f['status'] == 'unverified' &&
          f['friendly_name'] == 'Nohut POS Cloud').toList();
        if (pending.isNotEmpty) {
          if (confirmRestartPending == null || !await confirmRestartPending()) {
            throw const ProvisioningException('mfa_pending_enrollment');
          }
          final refreshed = await _json(base.replace(path: '/auth/v1/user'), 'GET', headers: auth());
          if (refreshed['_status'] != 200) throw const ProvisioningException('credentials_rejected');
          final current = refreshed['factors'];
          if (current is! List) throw const ProvisioningException('mfa_enrollment_failed');
          if (current.whereType<Map>().any((f) =>
              f['factor_type'] == 'totp' && f['status'] == 'verified')) return false;
          for (final f in pending) {
            final id = f['id'];
            if (id is! String || !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(id)) {
              throw const ProvisioningException('mfa_enrollment_failed');
            }
            if (!current.whereType<Map>().any((n) => n['id'] == id &&
                n['factor_type'] == 'totp' && n['status'] == 'unverified' &&
                n['friendly_name'] == 'Nohut POS Cloud')) {
              throw const ProvisioningException('mfa_enrollment_failed');
            }
            final removed = await _json(base.replace(path: '/auth/v1/factors/$id'),
                'DELETE', headers: auth());
            if (removed['_status'] != 200 && removed['_status'] != 204) {
              throw const ProvisioningException('mfa_enrollment_failed');
            }
          }
        }
      }
      // The provider returns a redundant SVG QR image alongside the short
      // otpauth URI. Accept a bounded larger response only for this call;
      // never render remote SVG or log its content.
      final enrolled = await _json(base.replace(path: '/auth/v1/factors'), 'POST',
          headers: auth(), body: {'factor_type': 'totp', 'friendly_name': 'Nohut POS Cloud'},
          maxResponseBytes: 2 * 1024 * 1024, oversizedCode: 'mfa_enroll_response_too_large');
      final id = enrolled['id'], totp = enrolled['totp'];
      final uri = totp is Map ? totp['uri'] : null;
      if (enrolled['_status'] != 200 && enrolled['_status'] != 201 ||
          id is! String || !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(id) ||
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
      if (!RegExp(r'^[0-9]{6}$').hasMatch(entered.trim())) {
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

  /// Reuse the existing password + TOTP flow for a single protected operation.
  /// Neither owner credentials nor access/refresh tokens are persisted.
  Future<T> withOwnerMfa<T>({required Uri url, required String publishableKey,
    required String email, required String password, required String totpCode,
    required Future<T> Function(String access) action}) async {
    final local=allowLoopbackHttpForTests&&url.scheme=='http'&&{'127.0.0.1','::1'}.contains(url.host);
    if ((!local&&url.scheme!='https')||url.host.isEmpty||url.userInfo.isNotEmpty||
      url.hasQuery||url.hasFragment||(url.path.isNotEmpty&&url.path!='/')||
      !SupabaseAgentTransport.isPublishableKey(publishableKey)) {
      throw const ProvisioningException('bundle_invalid');
    }
    final base = url;
    final key = {'apikey': publishableKey};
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

      return await action(access);
    } finally {
      // 5. The owner's session is only needed for setup.
      try {
        await _json(base.replace(path: '/auth/v1/logout', queryParameters: {'scope': 'local'}), 'POST',
            headers: {...key, 'Authorization': 'Bearer $access'}, body: {});
      } on Object catch (_) {}
      access = '';
    }
  }

  /// Fresh MFA preview returns only the exact generation to confirm.
  /// A preview never authorizes a retry or reserves a local operation.
  Future<({String inviteId,String state})> previewExistingStaffInviteRenewal({
    required AgentCredentials agent,
    required CloudAccountLinkPlan plan,
    required String email,
    required String password,
    required String totpCode,
  }) async {
    final device=await state.deviceId();
    if(device==null||!SetupBundle._uuid.hasMatch(device)){
      throw const ProvisioningException('not_owner_or_mfa');
    }
    return withOwnerMfa(url:agent.url,publishableKey:agent.publishableKey,
      email:email,password:password,totpCode:totpCode,action:(access) async {
        final result=await _json(agent.url.replace(path:'/rest/v1/rpc/nohut_preview_existing_staff_invite_renewal'),
          'POST',headers:{'apikey':agent.publishableKey,'Authorization':'Bearer $access'},body:{
            ...(plan.invitationArgs()..remove('p_expires_hours')),
            'p_agent_token':agent.token,'p_windows_device_id':device,
          });
        const fields={'_status','status','restaurant_id','username','pos_employee_id',
          'expected_invite_id','invite_state','retry_allowed'};
        final id=result['expected_invite_id'], inviteState=result['invite_state'];
        if(result['_status']!=200||result.keys.toSet().difference(fields).isNotEmpty||
          result['status']!='confirmation_required'||result['restaurant_id']!=agent.restaurantId||
          result['username']!=plan.cloudUsername||result['pos_employee_id']!=plan.employeeId||
          result['retry_allowed']!=false||id is! String||!SetupBundle._uuid.hasMatch(id)||
          !const {'pending','expired','locked'}.contains(inviteState)){
          throw const ProvisioningException('cloud_invite_reconciliation_required');
        }
        return (inviteId:id,state:inviteState as String);
      });
  }

  /// Explicit replacement of exactly the generation the owner confirmed.
  /// Review-only endpoint; no legacy fallback or automatic retry.
  Future<({String code,DateTime expiresAt})> renewExistingStaffCloudInvite({
    required AgentCredentials agent,
    required CloudAccountLinkPlan plan,
    required CloudAccountLinkPlan Function() revalidate,
    required CloudInviteDispatchGuard guard,
    required String expectedInviteId,
    required bool confirmed,
    required String email,
    required String password,
    required String totpCode,
  }) async {
    if(!confirmed||!SetupBundle._uuid.hasMatch(expectedInviteId)){
      throw const ProvisioningException('cloud_invite_reconciliation_required');
    }
    final device=await state.deviceId();
    if(device==null||!SetupBundle._uuid.hasMatch(device)){
      throw const ProvisioningException('not_owner_or_mfa');
    }
    return withOwnerMfa(url:agent.url,publishableKey:agent.publishableKey,
      email:email,password:password,totpCode:totpCode,action:(access)async{
        final headers={'apikey':agent.publishableKey,'Authorization':'Bearer $access'};
        final session=await _json(agent.url.replace(path:'/rest/v1/rpc/nohut_verify_existing_staff_first_link_owner'),
          'POST',headers:headers,body:{'p_agent_token':agent.token,'p_windows_device_id':device});
        if(session['_status']!=200||session['status']!='ok'||session['aal']!='aal2'||session['device_id']!=device){
          throw const ProvisioningException('not_owner_or_mfa');
        }
        if(session['restaurant_id']!=agent.restaurantId)throw const ProvisioningException('restaurant_mismatch');
        final transport=SupabaseAgentTransport(agent,allowLoopbackHttpForTests:allowLoopbackHttpForTests,timeout:timeout);
        final Map<String,dynamic> checkpoint;
        try{checkpoint=await transport.checkpoint();}finally{transport.close();}
        final fresh=revalidate();
        if(fresh.localUserId!=plan.localUserId||fresh.localUsername!=plan.localUsername||
          jsonEncode(fresh.invitationArgs())!=jsonEncode(plan.invitationArgs())){
          throw const ProvisioningException('cloud_link_stale');
        }
        try{
          guard.reserve(employeeId:fresh.employeeId,authorityEpoch:agent.authorityEpoch,
            checkpoint:checkpoint,expectedInviteId:expectedInviteId);
        }on CloudInviteGuardException catch(e){throw ProvisioningException(e.code);}
        final Map<String,dynamic> result;
        try{
          result=await _json(agent.url.replace(path:'/rest/v1/rpc/nohut_renew_existing_staff_first_link'),
            'POST',headers:headers,body:{
              ...(fresh.invitationArgs()..remove('p_expires_hours')),
              'p_agent_token':agent.token,'p_windows_device_id':device,
              'p_expected_seq':checkpoint['last_acked_seq'],
              'p_expected_revision':checkpoint['last_acked_revision'],
              'p_expected_invite_id':expectedInviteId,'p_confirm':true,
            });
        }on Object catch(_){throw const ProvisioningException('cloud_invite_outcome_unknown');}
        if(result['_status']!=200)throw const ProvisioningException('cloud_invite_refused');
        final code=result['code'],expires=result['expires_at'],invite=result['invite_id'];
        final expiry=expires is String?DateTime.tryParse(expires):null;
        if(result['username']!=fresh.cloudUsername||result['pos_employee_id']!=fresh.employeeId||
          result['role_template']!=fresh.role||invite is! String||!SetupBundle._uuid.hasMatch(invite)||
          invite.toLowerCase()==expectedInviteId.toLowerCase()||
          code is! String||!RegExp(r'^[A-Z0-9]{6}$').hasMatch(code)||
          expiry==null||!expiry.isUtc||!expiry.isAfter(DateTime.now().toUtc())){
          throw const ProvisioningException('cloud_invite_outcome_unknown');
        }
        try{guard.confirm(fresh.employeeId,expectedInviteId:expectedInviteId);}
        on Object catch(_){throw const ProvisioningException('cloud_invite_outcome_unknown');}
        return (code:code,expiresAt:expiry);
      });
  }

  /// Read-only recovery of an uncertain invitation. Does not clear the
  /// durable dispatch guard, regenerate a code or authorize a retry.
  Future<String> inspectExistingStaffCloudInvite({
    required AgentCredentials agent,
    required CloudAccountLinkPlan plan,
    required String email,
    required String password,
    required String totpCode,
  }) async {
    final device = await state.deviceId();
    if (device == null || !SetupBundle._uuid.hasMatch(device)) {
      throw const ProvisioningException('not_owner_or_mfa');
    }
    return withOwnerMfa(url: agent.url, publishableKey: agent.publishableKey,
      email: email, password: password, totpCode: totpCode, action: (access) async {
        final result = await _json(agent.url.replace(path: '/rest/v1/rpc/nohut_inspect_existing_staff_first_link'),
          'POST', headers: {'apikey':agent.publishableKey,'Authorization':'Bearer $access'}, body: {
            'p_agent_token':agent.token, 'p_windows_device_id':device,
            'p_username':plan.cloudUsername, 'p_pos_employee_id':plan.employeeId,
          });
        const allowed = {'not_found','pending','locked','expired','revoked',
          'account_active','account_inactive','conflict'};
        const fields = {'_status','status','restaurant_id','username','pos_employee_id','retry_allowed'};
        if (result['_status'] != 200 ||
            result.keys.toSet().difference(fields).isNotEmpty ||
            result['restaurant_id'] != agent.restaurantId ||
            result['username'] != plan.cloudUsername ||
            result['pos_employee_id'] != plan.employeeId ||
            result['retry_allowed'] != false ||
            !allowed.contains(result['status'])) {
          throw const ProvisioningException('cloud_invite_reconciliation_required');
        }
        return result['status'] as String;
      });
  }

  /// Prepared staff link, fresh owner AAL2 and the same registered Windows
  /// restaurant. No local activation reset, registration, or automatic retry.
  /// The caller must revalidate the live local link and sync readiness just
  /// before issuing; this method alone is not an activation UI.
  Future<({String code, DateTime expiresAt})> issueExistingStaffCloudInvite({
    required AgentCredentials agent,
    required CloudAccountLinkPlan plan,
    required CloudAccountLinkPlan Function() revalidate,
    required CloudInviteDispatchGuard guard,
    required String email,
    required String password,
    required String totpCode,
  }) async {
    final device = await state.deviceId();
    if (device == null || !SetupBundle._uuid.hasMatch(device)) {
      throw const ProvisioningException('not_owner_or_mfa');
    }
    return withOwnerMfa(url: agent.url, publishableKey: agent.publishableKey,
      email: email, password: password, totpCode: totpCode, action: (access) async {
        final headers = {'apikey': agent.publishableKey, 'Authorization': 'Bearer $access'};
        // Scoped fresh-provider proof; no old persistent-session preflight.
        // The issuance RPC repeats the same proof inside its transaction.
        final session = await _json(agent.url.replace(path: '/rest/v1/rpc/nohut_verify_existing_staff_first_link_owner'),
          'POST', headers: headers, body: {
            'p_agent_token': agent.token, 'p_windows_device_id': device,
          });
        if (session['_status'] != 200 || session['status'] != 'ok' ||
            session['aal'] != 'aal2' || session['device_id'] != device) {
          throw const ProvisioningException('not_owner_or_mfa');
        }
        if (session['restaurant_id'] != agent.restaurantId) {
          throw const ProvisioningException('restaurant_mismatch');
        }
        final transport = SupabaseAgentTransport(agent,
          allowLoopbackHttpForTests: allowLoopbackHttpForTests, timeout: timeout);
        final Map<String, dynamic> checkpoint;
        try {
          checkpoint = await transport.checkpoint();
        } finally {
          transport.close();
        }
        // Read-only collision check under the same verified owner session.
        // This is not an atomic server-side lock; the eventual production UI
        // still requires a reviewed server-side first-link contract.
        Future<void> requireNoExisting(String rpc, String employeeKey) async {
          final result = await _json(agent.url.replace(path: '/rest/v1/rpc/$rpc'),
            'POST', headers: headers, body: {});
          final rows = result['_list'];
          if (result['_status'] != 200 || rows is! List) {
            throw const ProvisioningException('cloud_invite_reconciliation_required');
          }
          for (final row in rows) {
            if (row is! Map || row['username'] is! String ||
                (row[employeeKey] != null && row[employeeKey] is! int)) {
              throw const ProvisioningException('cloud_invite_reconciliation_required');
            }
            if (row[employeeKey] == plan.employeeId ||
                (row['username'] as String).trim().toLowerCase() == plan.cloudUsername) {
              // Includes inactive accounts and historical invitations. Never
              // silently reset, revoke, or replace a previous cloud identity.
              throw const ProvisioningException('cloud_invite_reconciliation_required');
            }
          }
        }
        await requireNoExisting('nohut_admin_users', 'employee_id');
        await requireNoExisting('nohut_list_cloud_activation_invites', 'pos_employee_id');
        final fresh = revalidate();
        if (fresh.localUserId != plan.localUserId ||
            fresh.localUsername != plan.localUsername ||
            jsonEncode(fresh.invitationArgs()) != jsonEncode(plan.invitationArgs())) {
          throw const ProvisioningException('cloud_link_stale');
        }
        try {
          guard.reserve(employeeId: fresh.employeeId, authorityEpoch: agent.authorityEpoch,
            checkpoint: checkpoint);
        } on CloudInviteGuardException catch (e) {
          throw ProvisioningException(e.code);
        }
        final Map<String, dynamic> result;
        try {
          // First-link only. Never fall back to the legacy issuer, which can
          // revoke an earlier invite. This endpoint is a review contract and
          // must be deployed and independently verified before UI enablement.
          final args = fresh.invitationArgs()..remove('p_expires_hours');
          result = await _json(agent.url.replace(path: '/rest/v1/rpc/nohut_issue_existing_staff_first_link'),
            'POST', headers: headers, body: {
              ...args,
              'p_agent_token': agent.token,
              'p_windows_device_id': device,
              'p_expected_seq': checkpoint['last_acked_seq'],
              'p_expected_revision': checkpoint['last_acked_revision'],
            });
        } on Object catch (_) {
          // The server may have committed before the response was lost.
          // Never reissue automatically or expose a raw response/secret.
          throw const ProvisioningException('cloud_invite_outcome_unknown');
        }
        if (result['_status'] != 200) {
          throw const ProvisioningException('cloud_invite_refused');
        }
        final code = result['code'], expires = result['expires_at'], invite = result['invite_id'];
        final expiry = expires is String ? DateTime.tryParse(expires) : null;
        if (result['username'] != fresh.cloudUsername ||
            result['pos_employee_id'] != fresh.employeeId ||
            result['role_template'] != fresh.role ||
            invite is! String || !SetupBundle._uuid.hasMatch(invite) ||
            code is! String || !RegExp(r'^[A-Za-z0-9]{6}$').hasMatch(code) ||
            expiry == null || !expiry.isUtc || !expiry.isAfter(DateTime.now().toUtc())) {
          throw const ProvisioningException('cloud_invite_outcome_unknown');
        }
        try {
          guard.confirm(fresh.employeeId);
        } on Object catch (_) {
          throw const ProvisioningException('cloud_invite_outcome_unknown');
        }
        return (code: code, expiresAt: expiry);
      });
  }

  /// Bind only an existing authorized Windows device to the fresh MFA session.
  Future<void> bindIntegrationSession({required AgentCredentials agent,required String deviceId,required String access}) async {
    final res=await _json(agent.url.replace(path:'/rest/v1/rpc/nohut_shared_integration_bind'),'POST',headers:{'apikey':agent.publishableKey,'Authorization':'Bearer $access'},body:{'p_device_id':deviceId,'p_agent_token':agent.token});
    if(res['_status']!=200||res['status']!='ok')throw const ProvisioningException('not_owner_or_mfa');
  }

  /// Native secondary registration only, no agent enrollment or epoch rotation.
  Future<void> registerSecondaryIntegrationDevice({required Uri url,required String publishableKey,
    required String access,required String deviceId,required String ticket}) async {
    final res=await _json(url.replace(path:'/rest/v1/rpc/nohut_register_windows_device'),'POST',
      headers:{'apikey':publishableKey,'Authorization':'Bearer $access'},
      body:{'p_device_id':deviceId,'p_label':'Nohut POS Ek Windows','p_ticket':ticket.trim()});
    if(res['_status']!=200&&res['_status']!=204)throw const ProvisioningException('ticket_rejected');
  }

  Future<void> approveSecondaryIntegrationDevice({required AgentCredentials agent,required String primaryDevice,
    required String access,required String secondaryDevice,required String fingerprint}) async {
    final res=await _json(agent.url.replace(path:'/rest/v1/rpc/nohut_shared_secondary_approve'),'POST',
      headers:{'apikey':agent.publishableKey,'Authorization':'Bearer $access'},
      body:{'p_primary_device':primaryDevice,'p_agent_token':agent.token,'p_secondary_device':secondaryDevice,'p_fingerprint':fingerprint});
    if(res['_status']!=200||res['status']!='ok')throw const ProvisioningException('not_owner_or_mfa');
  }

  Future<bool> verifySecondaryIntegration({required Uri url,required String publishableKey,
    required String access,required String deviceId,required String proof,required bool google}) async {
    final res=await _json(url.replace(path:google?'/functions/v1/google-shared-config':'/functions/v1/trendyol-shared-config'),'POST',
      headers:{'apikey':publishableKey,'Authorization':'Bearer $access','x-nohut-device-id':deviceId,'x-nohut-secondary-token':proof},
      body:{'version':1,'action':'verify'});
    if(res['_status']!=200||res['status']!='ok'||res['version']!=1||res['configured'] is! bool)throw const ProvisioningException('not_owner_or_mfa');
    return res['configured']==true;
  }

  Future<({int count,double? rating})> secondaryGoogleSummary({required Uri url,required String publishableKey,
    required String access,required String deviceId,required String proof}) async {
    final res=await _json(url.replace(path:'/functions/v1/google-shared-config'),'POST',
      headers:{'apikey':publishableKey,'Authorization':'Bearer $access','x-nohut-device-id':deviceId,'x-nohut-secondary-token':proof},
      body:{'version':1,'action':'review_summary'});
    final count=res['totalReviewCount'],rating=res['averageRating'];
    if(res['_status']!=200||res['status']!='ok'||res['version']!=1||res['configured']!=true||
      count is! int||count<0||(count==0?rating!=null:(rating is! num||!rating.isFinite||rating<1||rating>5)))throw const ProvisioningException('not_owner_or_mfa');
    return(count:count,rating:rating is num?rating.toDouble():null);
  }

  Future<({List<Map<String,dynamic>> rows,String? next})> secondaryGoogleReviewPage({
    required Uri url,required String publishableKey,required String access,
    required String deviceId,required String proof,String? pageToken}) async {
    final res=await _json(url.replace(path:'/functions/v1/google-shared-config'),'POST',
      headers:{'apikey':publishableKey,'Authorization':'Bearer $access','x-nohut-device-id':deviceId,'x-nohut-secondary-token':proof},
      body:{'version':1,'action':'review_page',if(pageToken!=null)'pageToken':pageToken});
    final rows=res['reviews'],next=res['nextPageToken'];
    if(res['_status']!=200||res['status']!='ok'||res['version']!=1||res['configured']!=true||
      rows is! List||rows.length>20||(next!=null&&(next is! String||next.length>2048)))throw const ProvisioningException('not_owner_or_mfa');
    final mapped=<Map<String,dynamic>>[];
    for(final r in rows){
      if(r is! Map||r['reviewId'] is! String||r['stars'] is! int||(r['stars'] as int)<1||(r['stars'] as int)>5||
       r['comment'] is! String||(r['reply']!=null&&r['reply'] is! String))throw const ProvisioningException('not_owner_or_mfa');
      mapped.add({'reviewId':r['reviewId'],'stars':r['stars'],'comment':r['comment'],'updatedAt':r['updatedAt'],'reply':r['reply']});
    }
    return(rows:mapped,next:next as String?);
  }

  /// Runs the whole one-time setup. Throws [ProvisioningException] with a
  /// stable code; nothing sensitive is ever included in an exception.
  Future<AgentCredentials> provision({
    required SetupBundle bundle,
    required String email,
    required String password,
    required String totpCode,
  }) async {
    final base=bundle.url;
    final key={'apikey':bundle.publishableKey};
    return withOwnerMfa<AgentCredentials>(url:base,publishableKey:bundle.publishableKey,
      email:email,password:password,totpCode:totpCode,action:(access) async {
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
    });

  }
}
