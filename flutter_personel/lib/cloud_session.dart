/// Android side of the cloud sign-in (same login BFF as the PWAs):
/// Giriş / İlk Aktivasyon (6 characters) / PIN unlock. The refresh token is the
/// BFF's HttpOnly cookie, kept here only in [SessionStore] (Android Keystore in
/// production); the access token stays in memory. Passwords, codes and PINs are
/// never stored or logged.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

abstract interface class SessionStore {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

class CloudSessionInfo {
  const CloudSessionInfo({required this.username, required this.role, required this.isOwner,
      required this.hasPin, required this.grants, this.employeeId, this.permissionVersion});
  factory CloudSessionInfo.fromJson(Map<String, dynamic> j) => CloudSessionInfo(
        username: '${j['username'] ?? ''}',
        role: '${j['role'] ?? ''}',
        isOwner: j['is_owner'] == true,
        hasPin: j['has_pin'] == true,
        grants: [for (final g in (j['grants'] as List? ?? const [])) '$g'],
        employeeId: j['employee_id'] as int?,
        permissionVersion: j['permission_version'] as int?,
      );
  final String username, role;
  final bool isOwner, hasPin;
  final List<String> grants;
  final int? employeeId, permissionVersion;
}

sealed class AuthOutcome {
  const AuthOutcome();
}

class AuthOk extends AuthOutcome {
  const AuthOk(this.session, this.accessToken);
  final CloudSessionInfo session;
  final String accessToken;
}

class AuthRefused extends AuthOutcome {
  const AuthRefused(this.code, this.status);
  final String code;
  final int status;
}

const authMessages = <String, String>{
  'invalid_credentials': 'Giriş bilgileri hatalı.',
  'owner_setup_required': 'Yeni yönetici cihazı için sahip doğrulamasını kullanın.',
  'mfa_not_enrolled': 'Önce Windows üzerinden bulut doğrulamasını kurun.',
  'invalid_activation': 'Aktivasyon kodu geçersiz, süresi dolmuş veya kilitlenmiş. Yöneticiden yeni kod isteyin.',
  'too_many_attempts': 'Çok fazla deneme. Bir süre sonra tekrar deneyin.',
  'weak_pin': 'PIN 5 haneli rakam olmalı.',
  'invalid_pin': 'PIN hatalı.',
  'password_required': 'PIN kilitlendi. Kullanıcı adı ve PIN ile yeniden giriş yapın.',
  'auth_required': 'Oturum bitti. Yeniden giriş yapın.',
  'inactive': 'Hesabınız devre dışı. İşletme sahibine başvurun.',
  'signup_not_available': 'Hesap oluşturma şu an kapalı. Yöneticiye bildirin.',
  'not_configured': 'Bulut bağlantısı yapılandırılmadı.',
  'unavailable': 'Sunucuya ulaşılamadı. Bağlantıyı kontrol edin.',
};
String authMessage(String code) => authMessages[code] ?? 'İşlem tamamlanamadı.';

class CloudSession {
  CloudSession({
    required this.base,
    required this.client,
    required this.store,
    required this.newDeviceId,
    http.Client? http,
  }) : _http = http ?? _defaultClient() {
    if (base.scheme != 'https' || base.userInfo.isNotEmpty || base.hasQuery) throw ArgumentError('https base required');
  }
  static http.Client _defaultClient() => http.Client();

  /// e.g. https://nohut-personel.pages.dev (the BFF is same-origin with the PWA).
  final Uri base;
  final String client; // 'personel' | 'yonetici'
  final SessionStore store;
  final String Function() newDeviceId;
  final http.Client _http;
  String _access = '';

  static const _cookieKey = 'nohut.rt', _deviceKey = 'nohut.device';

  String get accessToken => _access;
  Future<bool> hasStoredSession() async => (await store.read(_cookieKey)) != null;
  Future<String> deviceId() async {
    final have = await store.read(_deviceKey);
    if (have != null && RegExp(r'^[0-9a-f-]{36}$').hasMatch(have)) return have;
    final id = newDeviceId();
    await store.write(_deviceKey, id);
    return id;
  }

  Future<AuthOutcome> _call(String action, Map<String, Object?> body, {bool bearer = false}) async {
    try {
      final cookie = await store.read(_cookieKey);
      final response = await _http
          .post(
            base.replace(path: '/api/auth/$action'),
            headers: {
              'Content-Type': 'application/json',
              'Origin': base.origin,
              if (cookie != null) 'Cookie': '__Host-nohut_rt=${Uri.encodeComponent(cookie)}',
              if (bearer && _access.isNotEmpty) 'Authorization': 'Bearer $_access',
            },
            body: jsonEncode({'deviceId': await deviceId(), 'client': client, ...body}),
          )
          .timeout(const Duration(seconds: 20));
      final data = response.body.isEmpty ? <String, dynamic>{} : (jsonDecode(response.body) as Map).cast<String, dynamic>();
      await _takeCookie(response.headers['set-cookie']);
      if (response.statusCode != 200) {
        final code = '${data['error'] ?? 'unavailable'}';
        if (const {'session_revoked', 'device_revoked', 'password_required', 'auth_required', 'inactive'}.contains(code)) {
          _access = '';
          await store.write(_cookieKey, null);
        }
        return AuthRefused(code, response.statusCode);
      }
      final token = data['accessToken'];
      if (token is String) {
        _access = token;
        return AuthOk(CloudSessionInfo.fromJson((data['session'] as Map).cast<String, dynamic>()), token);
      }
      return AuthOk(CloudSessionInfo.fromJson(((data['session'] ?? const {'status': 'ok'}) as Map).cast<String, dynamic>()), _access);
    } on Object {
      return const AuthRefused('unavailable', 0);
    }
  }

  Future<void> _takeCookie(String? header) async {
    if (header == null) return;
    final m = RegExp(r'__Host-nohut_rt=([^;]*)').firstMatch(header);
    if (m == null) return;
    final value = Uri.decodeComponent(m.group(1)!);
    await store.write(_cookieKey, value.isEmpty ? null : value);
  }

  /// First login on a phone or re-login: username + PIN. No password exists.
  Future<AuthOutcome> login(String username, String pin) =>
      _call('login', {'username': username.trim(), 'pin': pin.trim(), 'label': 'Android'});

  Future<AuthOutcome> ownerLogin(String username, String password, String code, String pin) =>
      _call('owner-login', {'username': username.trim(), 'password': password, 'code': code.trim(), 'pin': pin.trim(), 'label': 'Android'});

  Future<AuthOutcome> activate(String username, String code, String pin) => _call('activate', {
        'username': username.trim(),
        'code': code.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase(),
        'pin': pin.trim(),
        'label': 'Android',
      });

  Future<AuthOutcome> unlock(String pin) => _call('unlock', {'pin': pin.trim()});
  Future<AuthOutcome> setPin(String pin, {String? currentPin}) =>
      _call('pin', {'pin': pin.trim(), if (currentPin != null) 'currentPin': currentPin.trim()}, bearer: true);

  Future<void> logout() async {
    await _call('logout', const {}, bearer: true);
    _access = '';
    await store.write(_cookieKey, null);
  }
}
