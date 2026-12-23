/// Android side of the cloud sign-in (same login BFF as the PWAs):
/// Giriş / İlk Aktivasyon (6 characters) / PIN unlock. The refresh token is the
/// BFF's HttpOnly cookie, kept here only in [SessionStore] (Android Keystore in
/// production); the access token stays in memory. Passwords, codes and PINs are
/// never stored or logged.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import 'app_update.dart' show androidPhoneName;
import 'page_token.dart';
import 'web_push.dart' show webInstalled;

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

/// New username: the account waits for approval on the Nohut POS or a
/// Yönetici phone (BFF 202). The refresh cookie is kept for polling.
class AuthPending extends AuthOutcome {
  const AuthPending({this.device = false, this.codeRequired = false});
  /// Yönetici / owner new device (owner 2026-12-20): no session yet; the
  /// phone polls with the PIN and, after "Onayla" on the POS, types the code.
  final bool device;
  /// The POS approved; the 6-digit code it shows is needed now.
  final bool codeRequired;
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
  'invalid_username': 'Kullanıcı adı en az 3 harf olmalı (harf, rakam, nokta, tire).',
  'username_taken': 'Bu kullanıcı adı kullanılıyor. Başka bir ad deneyin.',
  'link_rejected': 'Giriş isteği reddedildi. Aynı kullanıcı adı ve PIN ile 2 dakika sonra yeniden onay isteyebilirsiniz.',
  'wrong_code': 'Kod hatalı. Nohut POS ekranındaki 6 haneli kodu girin.',
  'code_expired': 'Kodun süresi doldu veya çok fazla deneme yapıldı. Yeniden giriş yapıp tekrar onay isteyin.',
  'device_approval_required': 'Bu yeni cihaz için Nohut POS onayı gerekli. Yeniden giriş yapın.',
  'device_in_use': 'Bu telefon başka bir kullanıcıyla eşleşmiş. Tekrar deneyin.',
  'invalid_pin': 'PIN hatalı.',
  'password_required': 'PIN kilitlendi. Kullanıcı adı ve PIN ile yeniden giriş yapın.',
  'auth_required': 'Oturum bitti. Yeniden giriş yapın.',
  'inactive': 'Hesabınız devre dışı. İşletme sahibine başvurun.',
  'signup_not_available': 'Hesap oluşturma şu an kapalı. Yöneticiye bildirin.',
  'not_configured': 'Bulut bağlantısı yapılandırılmadı.',
  'unavailable': 'Sunucuya ulaşılamadı. Bağlantıyı kontrol edin.',
};
/// Why the last cloud call did not get an answer (shown under "Sunucuya
/// ulaşılamadı" so a phone screenshot tells network, TLS, storage and a
/// non-JSON page apart). No token, PIN or body of a request is kept.
String? lastCloudFailure;

String _failure(Object e, [int? status, String? body]) {
  final kind = e.runtimeType.toString();
  var text = e is FormatException && status != null
      ? 'HTTP $status: ${(body ?? '').replaceAll(RegExp(r'\s+'), ' ').trim()}'
      : '$kind: $e';
  if (text.length > 160) text = '${text.substring(0, 160)}…';
  return text;
}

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

  /// In a browser the refresh token stays in the BFF's HttpOnly cookie, which
  /// the browser keeps and sends itself (same origin). Only a marker that a
  /// session exists is stored here; the token never reaches Dart code.
  bool browserCookie = kIsWeb;
  /// What asks for access; the server adds the browser and the place.
  String? phoneName;
  String get _label => browserCookie ? (webInstalled() ? 'PWA' : 'Web') : phoneName ?? 'Android';

  /// One phone id per username: the database ties a device id to one person,
  /// so two people (or two test accounts) can use the same phone.
  String? deviceUser;
  String get _deviceSlot => deviceUser == null ? _deviceKey : '$_deviceKey.$deviceUser';

  /// Forgets this person's phone id (after "device_in_use"); a new one is made.
  Future<void> resetDevice() => store.write(_deviceSlot, null);

  String get accessToken => _access;

  /// When the current access token was issued (it lives about an hour).
  DateTime? accessAt;

  /// Owner 2026-12-22: refreshing the page does not ask for the PIN again.
  /// The short-lived access token stays in this browser tab (sessionStorage);
  /// closing the tab forgets it. The PIN itself is never stored.
  String? Function(String key) readTab = readPage;
  void Function(String key, String? value) writeTab = writePage;
  String? _tabUser;
  String get _tabKey => 'nohut.page.$client';
  static const _pageLife = Duration(minutes: 55);

  void keepPage() {
    if (!browserCookie || _access.isEmpty) return;
    writeTab(_tabKey, jsonEncode({'t': _access, 'u': _tabUser, 'at': accessAt?.millisecondsSinceEpoch}));
  }
  void forgetPage() { if (browserCookie) writeTab(_tabKey, null); }

  /// True: this tab was already unlocked before the refresh.
  bool resumePage() {
    if (!browserCookie) return false;
    try {
      final j = jsonDecode(readTab(_tabKey) ?? '') as Map;
      final at = DateTime.fromMillisecondsSinceEpoch(j['at'] as int), age = DateTime.now().difference(at);
      if (j['u'] != deviceUser || deviceUser == null || age.isNegative || age > _pageLife) throw const FormatException('old');
      _access = j['t'] as String;
      accessAt = at;
      _tabUser = deviceUser;
      return _access.isNotEmpty;
    } catch (_) {
      forgetPage();
      return false;
    }
  }

  /// A new token for a page that is still signed in, without the PIN.
  Future<AuthOutcome> renew() => _call('renew', const {}, bearer: true);

  /// Drops the token: the app asks for the PIN again (unlock).
  void lock() {
    _access = '';
    accessAt = null;
    forgetPage();
  }
  /// Pages BFF: https://host/api/auth/<action>. Supabase Edge Function
  /// (APK): https://ref.supabase.co/functions/v1/nohut-auth/<action>.
  Uri authUri(String action) {
    final prefix = base.path.replaceAll(RegExp(r'/+$'), '');
    return base.replace(path: prefix.isEmpty ? '/api/auth/$action' : '$prefix/$action');
  }

  Future<bool> hasStoredSession() async => (await store.read(_cookieKey)) != null;
  Future<String> deviceId() async {
    final have = await store.read(_deviceSlot);
    if (have != null && RegExp(r'^[0-9a-f-]{36}$').hasMatch(have)) return have;
    final id = newDeviceId();
    await store.write(_deviceSlot, id);
    return id;
  }

  Future<AuthOutcome> _call(String action, Map<String, Object?> body, {bool bearer = false}) async {
    int? status;
    String? raw;
    try {
      final cookie = await store.read(_cookieKey);
      final response = await _http
          .post(
            authUri(action),
            headers: {
              'Content-Type': 'application/json',
              if (!browserCookie) 'Origin': base.origin,
              if (cookie != null && !browserCookie) 'Cookie': '__Host-nohut_rt=${Uri.encodeComponent(cookie)}',
              if (bearer && _access.isNotEmpty) 'Authorization': 'Bearer $_access',
            },
            body: jsonEncode({'deviceId': await deviceId(), 'client': client, ...body}),
          )
          .timeout(const Duration(seconds: 20));
      status = response.statusCode;
      raw = response.body;
      final data = response.body.isEmpty ? <String, dynamic>{} : (jsonDecode(response.body) as Map).cast<String, dynamic>();
      if (browserCookie) {
        if (response.statusCode == 200 || response.statusCode == 202) await store.write(_cookieKey, '1');
      } else {
        await _takeCookie(response.headers['set-cookie']);
      }
      if (response.statusCode == 202 && data['pending'] == true) {
        return AuthPending(device: data['device'] == true, codeRequired: data['codeRequired'] == true);
      }
      if (response.statusCode != 200) {
        final code = '${data['error'] ?? 'unavailable'}';
        if (const {'session_revoked', 'device_revoked', 'password_required', 'auth_required', 'inactive'}.contains(code)) {
          _access = '';
          forgetPage();
          await store.write(_cookieKey, null);
        }
        return AuthRefused(code, response.statusCode);
      }
      final token = data['accessToken'];
      if (token is String) {
        _access = token;
        accessAt = DateTime.now();
        final who = CloudSessionInfo.fromJson((data['session'] as Map).cast<String, dynamic>());
        _tabUser = who.username.toLowerCase();
        keepPage();
        return AuthOk(who, token);
      }
      return AuthOk(CloudSessionInfo.fromJson(((data['session'] ?? const {'status': 'ok'}) as Map).cast<String, dynamic>()), _access);
    } on Object catch (e) {
      lastCloudFailure = _failure(e, status, raw);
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

  /// Username check before the PIN step: {status: member|owner|inactive|
  /// pending|new|invalid, role?}. Creates nothing; null when unreachable.
  Future<Map<String, dynamic>?> check(String username) async {
    try {
      final response = await _http
          .post(
            authUri('check'),
            headers: {'Content-Type': 'application/json', if (!browserCookie) 'Origin': base.origin},
            body: jsonEncode({'deviceId': await deviceId(), 'client': client, 'username': username.trim().toLowerCase()}),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 429) return const {'status': 'too_many_attempts'};
      if (response.statusCode != 200) {
        lastCloudFailure = 'HTTP ${response.statusCode} (check)';
        return null;
      }
      return (jsonDecode(response.body) as Map).cast<String, dynamic>();
    } on Object catch (e) {
      lastCloudFailure = _failure(e);
      return null;
    }
  }

  /// First login on a phone or re-login: username + PIN. No password exists.
  Future<AuthOutcome> login(String username, String pin) =>
      _call('login', {'username': username.trim(), 'pin': pin.trim(), 'label': _label});

  /// One app for everyone: a member signs in, a new name waits for approval.
  Future<AuthOutcome> join(String username, String pin) async {
    deviceUser = username.trim().toLowerCase();
    if (!browserCookie) phoneName ??= await androidPhoneName();
    return _call('join', {'username': deviceUser, 'pin': pin.trim(), 'label': _label});
  }

  /// Polls a pending join with the refresh cookie; the PIN is needed only to
  /// finish the sign-in once approved.
  Future<AuthOutcome> joinStatus(String username, String pin, {bool device = false, String? code}) {
    deviceUser = username.trim().toLowerCase();
    return _call('join-status', {'username': deviceUser, 'pin': pin.trim(), 'label': _label,
      if (device) 'device': true, if (code != null && code.isNotEmpty) 'code': code.trim()});
  }

  Future<AuthOutcome> ownerLogin(String username, String password, String code, String pin) =>
      _call('owner-login', {'username': username.trim(), 'password': password, 'code': code.trim(), 'pin': pin.trim(), 'label': _label});

  Future<AuthOutcome> activate(String username, String code, String pin) => _call('activate', {
        'username': username.trim(),
        'code': code.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase(),
        'pin': pin.trim(),
        'label': _label,
      });

  Future<AuthOutcome> unlock(String pin) => _call('unlock', {'pin': pin.trim()});
  /// New PIN and / or username (owner 2026-12-22); the current PIN is checked
  /// by the server. After a rename the phone id moves with the person.
  Future<AuthOutcome> account(String currentPin, {String? pin, String? username}) async {
    final name = username?.trim().toLowerCase();
    final out = await _call('account', {'currentPin': currentPin.trim(),
      if (pin != null) 'pin': pin.trim(), if (name != null) 'username': name}, bearer: true);
    if (out is AuthOk && deviceUser != null && out.session.username.toLowerCase() != deviceUser) {
      final id = await deviceId(), old = _deviceSlot;
      deviceUser = out.session.username.toLowerCase();
      await store.write(_deviceSlot, id);
      await store.write(old, null);
    }
    return out;
  }
  Future<AuthOutcome> setPin(String pin, {String? currentPin}) =>
      _call('pin', {'pin': pin.trim(), if (currentPin != null) 'currentPin': currentPin.trim()}, bearer: true);

  Future<void> logout() async {
    await _call('logout', const {}, bearer: true);
    _access = '';
    forgetPage();
    await store.write(_cookieKey, null);
  }
}

