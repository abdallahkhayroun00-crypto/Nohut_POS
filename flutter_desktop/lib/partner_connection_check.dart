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

/// What a connection needs, one by one. A green answer to one step says
/// nothing about the next one.
enum PartnerStage {
  auth('Kimlik doğrulama'),
  restaurant('Restoran eşleşmesi'),
  permissions('API izinleri'),
  live('Canlı sipariş akışı');

  const PartnerStage(this.label);

  final String label;
}

enum PartnerStageState { ok, failed, unknown }

enum PartnerCheckResult {
  reentryNeeded(
    'Bu kayıt eski formdan kaldı ve hangi sağlayıcıya ait olduğu doğrulanmadı. Bilgileri yeniden girin.',
  ),
  credentialsMissing('Önce API Bilgilerini Kaydet adımını tamamlayın.'),
  addressMissing(
    'Bilgileri Düzenle bölümüne sağlayıcının verdiği POS API adresini girin.',
  ),
  addressInvalid('Sağlayıcının verdiği geçerli HTTPS POS API adresini girin.'),
  authRejected(
    'Platform kimlik bilgilerini kabul etmedi. Bilgileri kontrol edin.',
    failed: PartnerStage.auth,
  ),
  permissionDenied(
    'Platform bu bilgilerle erişime izin vermedi. API iznini sağlayıcıya sorun.',
    failed: PartnerStage.permissions,
  ),
  endpointUnavailable('POS API adresini ve test/canlı ortamını kontrol edin.'),
  rateLimited('Platform istek sınırına ulaşıldı. Biraz sonra tekrar deneyin.'),
  providerUnavailable('Platform geçici olarak yanıt veremiyor.'),
  unreachable('Platforma ulaşılamadı. İnternet bağlantısını kontrol edin.'),
  unexpected('Platform beklenen doğrulama yanıtını vermedi.'),
  wrongBranch(
    'API anahtarı geçerli, ama yazılan restoran veya zincire ait değil.',
    passed: [PartnerStage.auth],
    failed: PartnerStage.restaurant,
  ),
  migrosInactive(
    'Restoran doğrulandı. Entegrasyon Migros tarafında kapalı.',
    passed: [PartnerStage.auth, PartnerStage.restaurant],
    failed: PartnerStage.live,
  ),
  migrosActive(
    'Restoran doğrulandı. Sipariş alma henüz doğrulanmadı.',
    passed: [PartnerStage.auth, PartnerStage.restaurant],
  ),
  yemeksepetiAuthenticated(
    'Kullanıcı adı ve parola doğru. Restoran ve sipariş alma henüz doğrulanmadı.',
    passed: [PartnerStage.auth],
  ),
  testBuild('TEST sürümünde platform bağlantı testi kapalı.');

  const PartnerCheckResult(this.message, {this.passed = const [], this.failed});

  final String message;
  final List<PartnerStage> passed;
  final PartnerStage? failed;

  PartnerStageState stage(PartnerStage s) => passed.contains(s)
      ? PartnerStageState.ok
      : failed == s
      ? PartnerStageState.failed
      : PartnerStageState.unknown;

  /// Only when every step was proven, a real order included.
  bool get connected => PartnerStage.values.every(passed.contains);
}

typedef PartnerCheckRequest =
    Future<({int status, String body})> Function(
      Uri url, {
      required Map<String, String> headers,
      String? form,
    });

/// Records written by this form. Older ones held ids and keys whose provider
/// nobody checked, so they are never sent anywhere.
const partnerFormVersion = 2;

bool partnerRecordCurrent(Map<String, dynamic>? record) =>
    record?['formVersion'] == partnerFormVersion;

/// The provider's test environment, never real orders.
bool partnerTestAddress(String address) =>
    (Uri.tryParse(address.trim())?.host ?? '').contains('.stg.');

/// Null when [value] can be the id [partner] gives to a restaurant.
String? partnerRestaurantIdError(PartnerApi partner, String value) {
  final id = value.trim();
  return switch (partner) {
    PartnerApi.yemeksepeti =>
      id.isEmpty
          ? 'Platform Vendor ID gerekli.'
          : !RegExp(r'^[A-Za-z0-9_-]{2,40}$').hasMatch(id) ||
                RegExp(r'^\d+$').hasMatch(id)
          ? 'Platform Vendor ID harf içeren kısa bir koddur. Mağaza numarası değildir.'
          : null,
    PartnerApi.migrosYemek =>
      RegExp(r'^\d{4,20}$').hasMatch(id)
          ? null
          : 'Restoran ID yalnız rakamlardan oluşur.',
  };
}

String? partnerChainIdError(PartnerApi partner, String value) {
  final id = value.trim();
  return switch (partner) {
    PartnerApi.yemeksepeti =>
      RegExp(r'^[A-Za-z0-9_-]{2,60}$').hasMatch(id)
          ? null
          : 'Chain Code gerekli.',
    PartnerApi.migrosYemek =>
      RegExp(r'^\d{1,20}$').hasMatch(id)
          ? null
          : 'Zincir ID yalnız rakamlardan oluşur.',
  };
}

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
      // The provider names the region's host together with the credentials.
      if (!RegExp(
            r'^integration-middleware\.[a-z0-9-]+\.restaurant-partners\.com$',
          ).hasMatch(uri.host) ||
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
  if (credentials != null && !partnerRecordCurrent(credentials)) {
    return PartnerCheckResult.reentryNeeded;
  }
  if (key.isEmpty ||
      partnerRestaurantIdError(partner, restaurantId) != null ||
      partnerChainIdError(partner, chainId) != null ||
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
      case 401:
        return PartnerCheckResult.authRejected;
      case 403:
        return PartnerCheckResult.permissionDenied;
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
