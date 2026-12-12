import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'test_build.dart';

enum PartnerApi {
  yemeksepeti('Yemeksepeti'),
  migrosYemek('Migros Yemek');

  const PartnerApi(this.label);

  final String label;
}

enum PartnerCheckResult {
  credentialsMissing('Önce API Bilgilerini Kaydet adımını tamamlayın.'),
  addressMissing(
    'Bilgileri Düzenle bölümüne sağlayıcının verdiği POS API adresini girin.',
  ),
  addressInvalid('Sağlayıcının verdiği geçerli HTTPS POS API adresini girin.'),
  authRejected(
    'API kimlik bilgilerini veya verilen API izinlerini kontrol edin.',
  ),
  endpointUnavailable('POS API adresini ve test/canlı ortamını kontrol edin.'),
  rateLimited('Platform istek sınırına ulaşıldı. Biraz sonra tekrar deneyin.'),
  providerUnavailable('Platform geçici olarak yanıt veremiyor.'),
  unreachable('Platforma ulaşılamadı. İnternet bağlantısını kontrol edin.'),
  unexpected('Platform beklenen doğrulama yanıtını vermedi.'),
  wrongBranch('API anahtarı kayıtlı restoran veya zincir ile eşleşmedi.'),
  migrosInactive(
    'Restoran doğrulandı · Entegrasyon Migros tarafında pasif.',
    verified: true,
  ),
  migrosActive(
    'Restoran doğrulandı · Entegrasyon Migros tarafında aktif.',
    verified: true,
  ),
  yemeksepetiAuthenticated(
    'POS API kimliği doğrulandı · Şube ve sipariş akışı ayrıca doğrulanmalı.',
    verified: true,
  ),
  testBuild('TEST sürümünde platform bağlantı testi kapalı.');

  const PartnerCheckResult(this.message, {this.verified = false});

  final String message;
  final bool verified;
}

typedef PartnerCheckRequest =
    Future<({int status, String body})> Function(
      Uri url, {
      required Map<String, String> headers,
      String? form,
    });

/// Only accepts provider HTTPS origins and plain API path prefixes.
Uri? partnerApiBase(PartnerApi partner, String address) {
  final uri = Uri.tryParse(address.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      uri.authority.contains('@') ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }

  switch (partner) {
    case PartnerApi.yemeksepeti:
      const middlewareHosts = {
        'integration-middleware.eu.restaurant-partners.com',
        'integration-middleware.stg.restaurant-partners.com',
      };
      if (!middlewareHosts.contains(uri.host) ||
          (uri.path.isNotEmpty && uri.path != '/')) {
        return null;
      }
    case PartnerApi.migrosYemek:
      const domains = ['migrosonline.com', 'migros.com.tr'];
      if (!domains.any((domain) => uri.host.endsWith('.$domain')) ||
          uri.pathSegments.any(
            (part) => !RegExp(r'^[a-zA-Z0-9_-]*$').hasMatch(part),
          )) {
        return null;
      }
  }
  return uri;
}

/// Tests the credential and restaurant metadata only. The raw response and any
/// access token remain transient and are never returned to the settings UI.
Future<PartnerCheckResult> checkPartnerConnection(
  PartnerApi partner,
  Map<String, dynamic>? credentials, {
  PartnerCheckRequest? request,
}) async {
  if (nohutTestBuild) return PartnerCheckResult.testBuild;
  final key = (credentials?['apiKey'] as String?)?.trim() ?? '';
  final secret = (credentials?['apiSecret'] as String?)?.trim() ?? '';
  final restaurantId = '${credentials?['restaurantId'] ?? ''}'.trim();
  final chainId = '${credentials?['chainId'] ?? ''}'.trim();
  if (key.isEmpty ||
      restaurantId.isEmpty ||
      (partner == PartnerApi.yemeksepeti && secret.isEmpty)) {
    return PartnerCheckResult.credentialsMissing;
  }

  final address = (credentials?['apiBase'] as String?)?.trim() ?? '';
  if (address.isEmpty) return PartnerCheckResult.addressMissing;
  final base = partnerApiBase(partner, address);
  if (base == null) return PartnerCheckResult.addressInvalid;

  final send = request ?? _request;
  try {
    final response = switch (partner) {
      PartnerApi.migrosYemek => await send(
        base.replace(
          pathSegments: [
            ...base.pathSegments.where((part) => part.isNotEmpty),
            'Store',
            'GetStoreDetail',
          ],
        ),
        headers: {'XApiKey': key},
      ),
      PartnerApi.yemeksepeti => await send(
        base.replace(path: '/v2/login'),
        headers: const {},
        form: Uri(
          queryParameters: {
            'grant_type': 'client_credentials',
            'username': key,
            'password': secret,
          },
        ).query,
      ),
    };
    switch (response.status) {
      case 200:
        final decoded = jsonDecode(response.body);
        if (decoded is! Map) return PartnerCheckResult.unexpected;
        return switch (partner) {
          PartnerApi.migrosYemek => _migrosResult(
            decoded,
            restaurantId,
            chainId,
          ),
          PartnerApi.yemeksepeti => _yemeksepetiResult(decoded),
        };
      case 401 || 403:
        return PartnerCheckResult.authRejected;
      case 404 || 405:
        return PartnerCheckResult.endpointUnavailable;
      case 429:
        return PartnerCheckResult.rateLimited;
      case >= 500:
        return PartnerCheckResult.providerUnavailable;
      default:
        return PartnerCheckResult.unexpected;
    }
  } on FormatException {
    return PartnerCheckResult.unexpected;
  } on TimeoutException {
    return PartnerCheckResult.unreachable;
  } on IOException {
    return PartnerCheckResult.unreachable;
  } on ArgumentError {
    return PartnerCheckResult.credentialsMissing;
  }
}

PartnerCheckResult _migrosResult(
  Map response,
  String restaurant,
  String chain,
) {
  if (response['success'] == false) return PartnerCheckResult.authRejected;
  final store = response['data'];
  if (response['success'] != true || store is! Map) {
    return PartnerCheckResult.unexpected;
  }
  final active = store['integrationIsActive'];
  final storeId = _positiveId(store['id']);
  final groupId = _positiveId(store['storeGroupId']);
  if (active is! bool ||
      storeId == null ||
      (chain.isNotEmpty && groupId == null)) {
    return PartnerCheckResult.unexpected;
  }
  if (storeId != _positiveId(restaurant) ||
      (chain.isNotEmpty && groupId != _positiveId(chain))) {
    return PartnerCheckResult.wrongBranch;
  }
  return active
      ? PartnerCheckResult.migrosActive
      : PartnerCheckResult.migrosInactive;
}

BigInt? _positiveId(Object? value) {
  if (value is! int && value is! String) return null;
  final id = BigInt.tryParse('$value');
  return id != null && id > BigInt.zero ? id : null;
}

PartnerCheckResult _yemeksepetiResult(Map response) {
  final token = response['access_token'];
  final tokenType = response['token_type'];
  final expiresIn = response['expires_in'];
  if (token is! String ||
      token.trim().isEmpty ||
      tokenType is! String ||
      tokenType.toLowerCase() != 'bearer' ||
      expiresIn is! num ||
      expiresIn <= 0) {
    return PartnerCheckResult.unexpected;
  }
  return PartnerCheckResult.yemeksepetiAuthenticated;
}

Future<({int status, String body})> _request(
  Uri url, {
  required Map<String, String> headers,
  String? form,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    return await (() async {
      final request = await client.openUrl(form == null ? 'GET' : 'POST', url);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      headers.forEach(request.headers.set);
      if (form != null) {
        request.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
        );
        request.write(form);
      }
      final response = await request.close();
      if (response.statusCode != 200) {
        return (status: response.statusCode, body: '');
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 16 * 1024) {
          throw const FormatException('Unexpected response size.');
        }
        bytes.addAll(chunk);
      }
      return (status: response.statusCode, body: utf8.decode(bytes));
    })().timeout(const Duration(seconds: 12));
  } finally {
    client.close(force: true);
  }
}
