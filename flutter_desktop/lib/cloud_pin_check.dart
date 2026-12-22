/// "Same PIN everywhere" for the restaurant website (owner 2026-12-22).
///
/// The website served by Nohut POS keeps its own accounts, so the PIN of the
/// cloud app was refused there. When a PIN is not the local one, the POS asks
/// Supabase Auth whether it is that person's cloud PIN. Only Personel: a
/// Yönetici or the owner still needs the PIN set on this PC.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

typedef CloudPinPost = Future<(int, Object?)> Function(String path, Map<String, Object?> body, {String? bearer});

class CloudPinCheck {
  CloudPinCheck(this._post);
  final CloudPinPost _post;

  /// Uses the Supabase project this PC is linked to.
  factory CloudPinCheck.http(Uri base, String publishableKey,
      {Duration timeout = const Duration(seconds: 8)}) =>
      CloudPinCheck((path, body, {bearer}) async {
        final client = HttpClient()..connectionTimeout = timeout;
        try {
          final request = await client.postUrl(base.resolve(path)).timeout(timeout);
          request.headers.contentType = ContentType.json;
          request.headers.set('apikey', publishableKey);
          if (bearer != null) request.headers.set('Authorization', 'Bearer $bearer');
          request.write(jsonEncode(body));
          final response = await request.close().timeout(timeout);
          final text = await response.transform(utf8.decoder).join().timeout(timeout);
          return (response.statusCode, text.isEmpty ? null : jsonDecode(text) as Object?);
        } finally {
          client.close(force: true);
        }
      });

  static const _domain = 'users.nohut.invalid';

  /// Same derivation as the sign-in service (bff.ts `pinPassword`).
  static Future<String> derive(String pin, String username) async {
    final key = await Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 100000, bits: 256).deriveKey(
      secretKey: SecretKey(utf8.encode('nohut-pin-v1|$pin')),
      nonce: utf8.encode('nohut-login|$username|$_domain'),
    );
    return base64UrlEncode(await key.extractBytes()).replaceAll('=', '');
  }

  /// True only for an active Personel cloud account with exactly this PIN.
  /// Offline or any doubt is false: the local PIN keeps working on its own.
  Future<bool> matches(String username, String pin) async {
    final name = username.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9][a-z0-9._-]{2,31}$').hasMatch(name) || !RegExp(r'^[0-9]{5}$').hasMatch(pin)) return false;
    try {
      final (code, status) = await _post('/rest/v1/rpc/nohut_link_username_status', {'p_username': name});
      if (code != 200 || status is! Map || status['status'] != 'member' || status['role'] != 'Personel') return false;
      final (ok, tokens) = await _post('/auth/v1/token?grant_type=password',
          {'email': '$name@$_domain', 'password': await derive(pin, name)});
      final access = tokens is Map ? tokens['access_token'] : null;
      if (ok != 200 || access is! String) return false;
      // Only a check: this session is closed at once and never stored.
      unawaited(_post('/auth/v1/logout?scope=local', const {}, bearer: access).then((_) {}, onError: (_) {}));
      return true;
    } catch (_) {
      return false;
    }
  }
}
