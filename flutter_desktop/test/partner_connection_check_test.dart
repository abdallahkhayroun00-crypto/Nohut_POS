import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/partner_connection_check.dart';
import 'package:nohut_falafel_desktop/partner_credentials.dart';
import 'package:nohut_falafel_desktop/windows_vault.dart';

const migros = PartnerApi.migrosYemek;
const yemeksepeti = PartnerApi.yemeksepeti;
const migrosConfig = {
  'apiBase': 'https://api-example.migrosonline.com/gourmet/v1/',
  'apiKey': 'fixture-key',
  'restaurantId': '23000000012345',
  'chainId': '10000',
  'formVersion': partnerFormVersion,
};
const yemeksepetiConfig = {
  'apiBase': 'https://integration-middleware.stg.restaurant-partners.com/',
  'apiKey': 'fixture+user',
  'apiSecret': 'fixture&password',
  'restaurantId': 'ab1c',
  'chainId': 'fixture-chain',
  'formVersion': partnerFormVersion,
};

PartnerCheckRequest reply(int status, Object body) =>
    (uri, {required headers, form}) async =>
        (status: status, body: jsonEncode(body));

Map<String, Object> storeDetails({
  bool integrationActive = true,
  Object store = 23000000012345,
  Object chain = 10000,
}) => {
  'success': true,
  'data': {
    'integrationIsActive': integrationActive,
    'id': store,
    'storeGroupId': chain,
    'active': !integrationActive,
  },
};

class _MemoryVault extends WindowsVault {
  _MemoryVault(this.values) : super(File('unused-fixture-vault'));

  Map<String, dynamic> values;

  @override
  Future<Map<String, dynamic>?> load() async => values;

  @override
  Future<void> save(Map<String, dynamic> fields) async => values = fields;
}

void main() {
  testWidgets('a saved Migros key can add a test address without reentry', (
    tester,
  ) async {
    final vault = _MemoryVault({...migrosConfig}..remove('apiBase'));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PartnerCredentialsCard(
              partner: migros,
              databasePath: 'fixture-pos',
              portalUrl: 'https://restoran.migrosonline.com/login',
              credentialVault: vault,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Bağlantıyı Test Et'));
    await tester.pumpAndSettle();
    expect(
      find.text(PartnerCheckResult.addressMissing.message),
      findsOneWidget,
    );
    expect(find.text('fixture-key'), findsNothing);

    await tester.tap(find.text('Bilgileri Düzenle'));
    await tester.pumpAndSettle();
    final address = find.widgetWithText(
      TextFormField,
      'POS API Adresi (bağlantı testi için)',
    );
    await tester.ensureVisible(address);
    await tester.enterText(address, 'https://unrelated.test');
    await tester.tap(find.text('Güvenli Kaydet'));
    await tester.pumpAndSettle();
    expect(
      find.text(PartnerCheckResult.addressInvalid.message),
      findsOneWidget,
    );
    expect(vault.values, isNot(contains('apiBase')));

    await tester.enterText(address, '${migrosConfig['apiBase']}');
    await tester.tap(find.text('Güvenli Kaydet'));
    await tester.pumpAndSettle();
    expect(vault.values['apiBase'], migrosConfig['apiBase']);
    expect(vault.values['apiKey'], migrosConfig['apiKey']);
    expect(vault.values['restaurantId'], migrosConfig['restaurantId']);
    expect(find.text(PartnerCheckResult.addressMissing.message), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test(
    'legacy saved keys and missing credentials do not send a request',
    () async {
      Future<({int status, String body})> reject(
        Uri uri, {
        required Map<String, String> headers,
        String? form,
      }) async => throw StateError('No request expected');
      expect(
        await checkPartnerConnection(migros, null, request: reject),
        PartnerCheckResult.credentialsMissing,
      );
      expect(
        await checkPartnerConnection(migros, {
          ...migrosConfig,
          'apiBase': '',
        }, request: reject),
        PartnerCheckResult.addressMissing,
      );
      expect(
        await checkPartnerConnection(yemeksepeti, {
          ...yemeksepetiConfig,
          'apiBase': 'https://yemeksepeti.partner.deliveryhero.io',
        }, request: reject),
        PartnerCheckResult.addressInvalid,
      );
      for (final address in [
        'https://api.hemenyolda.com',
        'https://api-example.migrosonline.com.evil.test',
        'https://evil.test@api-example.migrosonline.com',
        'http://api-example.migrosonline.com',
        'https://api-example.migrosonline.com:8443',
        'https://api-example.migrosonline.com/?redirect=elsewhere',
        'https://api-example.migrosonline.com/#secret',
        'https://api-example.migrosonline.com/%2F%2Fevil',
      ]) {
        expect(
          await checkPartnerConnection(migros, {
            ...migrosConfig,
            'apiBase': address,
          }, request: reject),
          PartnerCheckResult.addressInvalid,
          reason: address,
        );
      }
    },
  );

  test('Migros checks the saved branch and actual integration flag', () async {
    final result = await checkPartnerConnection(
      migros,
      migrosConfig,
      request: (uri, {required headers, form}) async {
        expect(
          uri.toString(),
          'https://api-example.migrosonline.com/gourmet/v1/Store/GetStoreDetail',
        );
        expect(headers, {'XApiKey': 'fixture-key'});
        expect(form, isNull);
        return (status: 200, body: jsonEncode(storeDetails()));
      },
    );
    expect(result, PartnerCheckResult.migrosActive);
    expect(
      await checkPartnerConnection(
        migros,
        migrosConfig,
        request: reply(200, storeDetails(integrationActive: false)),
      ),
      PartnerCheckResult.migrosInactive,
    );
    expect(
      await checkPartnerConnection(
        migros,
        migrosConfig,
        request: reply(200, storeDetails(chain: '10001')),
      ),
      PartnerCheckResult.wrongBranch,
    );
    expect(
      await checkPartnerConnection(
        migros,
        migrosConfig,
        request: reply(200, storeDetails(store: '23000000054321')),
      ),
      PartnerCheckResult.wrongBranch,
    );
  });

  test('Yemeksepeti tests only the documented Restaurant POS login', () async {
    final result = await checkPartnerConnection(
      yemeksepeti,
      yemeksepetiConfig,
      request: (uri, {required headers, form}) async {
        expect(
          uri.toString(),
          'https://integration-middleware.stg.restaurant-partners.com/v2/login',
        );
        expect(headers, isEmpty);
        expect(Uri.splitQueryString(form!), {
          'username': 'fixture+user',
          'password': 'fixture&password',
          'grant_type': 'client_credentials',
        });
        return (
          status: 200,
          body:
              '{"access_token":"fixture-token","token_type":"bearer","expires_in":1800}',
        );
      },
    );
    expect(result, PartnerCheckResult.yemeksepetiAuthenticated);
    expect(result.message, isNot(contains('fixture-token')));
    expect(
      await checkPartnerConnection(
        yemeksepeti,
        yemeksepetiConfig,
        request: reply(200, {'access_token': 'fixture-token'}),
      ),
      PartnerCheckResult.unexpected,
    );
  });

  test('each step is reported alone and nothing is called connected', () {
    const ok = PartnerStageState.ok, no = PartnerStageState.failed, open = PartnerStageState.unknown;
    List<PartnerStageState> steps(PartnerCheckResult r) => [for (final s in PartnerStage.values) r.stage(s)];
    expect(steps(PartnerCheckResult.yemeksepetiAuthenticated), [ok, open, open, open]);
    expect(steps(PartnerCheckResult.migrosActive), [ok, ok, open, open]);
    expect(steps(PartnerCheckResult.migrosInactive), [ok, ok, open, no]);
    expect(steps(PartnerCheckResult.wrongBranch), [ok, no, open, open]);
    expect(steps(PartnerCheckResult.authRejected), [no, open, open, open]);
    expect(steps(PartnerCheckResult.permissionDenied), [open, open, no, open]);
    // No check here receives a real order, so none may say "connected".
    expect(PartnerCheckResult.values.where((r) => r.connected), isEmpty);
  });

  test('ids of the wrong kind are refused before any request', () async {
    expect(partnerRestaurantIdError(yemeksepeti, 'ab1c'), isNull);
    expect(partnerRestaurantIdError(yemeksepeti, '1234567'), isNotNull); // a shop number
    expect(partnerRestaurantIdError(migros, '23000000012345'), isNull);
    expect(partnerRestaurantIdError(migros, 'ab1c'), isNotNull);
    expect(partnerChainIdError(yemeksepeti, ''), isNotNull);
    expect(partnerChainIdError(migros, 'fixture-chain'), isNotNull);
    expect(partnerTestAddress(yemeksepetiConfig['apiBase']! as String), isTrue);
    expect(partnerTestAddress(migrosConfig['apiBase']! as String), isFalse);
    for (final (partner, config) in [(migros, migrosConfig), (yemeksepeti, yemeksepetiConfig)]) {
      expect(
        await checkPartnerConnection(partner, {...config}..remove('formVersion'),
          request: (uri, {required headers, form}) async => throw StateError('No request expected')),
        PartnerCheckResult.reentryNeeded);
    }
  });

  testWidgets('an old record is not shown, tested or reused', (tester) async {
    final vault = _MemoryVault({...yemeksepetiConfig, 'apiKey': 'old-key', 'restaurantId': '1234567'}
      ..remove('formVersion'));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: PartnerCredentialsCard(partner: yemeksepeti, databasePath: 'fixture-pos',
        portalUrl: 'https://partner-app.yemeksepeti.com/', credentialVault: vault)))));
    await tester.pumpAndSettle();
    expect(find.text(PartnerCheckResult.reentryNeeded.message), findsOneWidget);
    expect(find.textContaining('1234567'), findsNothing);
    expect(find.text('Doğrulanmadı'), findsNWidgets(4));

    Future<void> type(String key, String value) async {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.enterText(find.byKey(ValueKey(key)), value);
    }
    await tester.ensureVisible(find.text('API Bilgilerini Kaydet'));
    await tester.tap(find.text('API Bilgilerini Kaydet'));
    await tester.pumpAndSettle();
    await type('partner-chain', 'fixture-chain');
    await type('partner-restaurant', '1234567');
    await tester.tap(find.text('Güvenli Kaydet'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mağaza numarası değildir'), findsOneWidget);
    await type('partner-restaurant', 'ab1c');
    await tester.tap(find.text('Güvenli Kaydet'));
    await tester.pumpAndSettle();
    // The old key is not taken over.
    expect(find.text('POS kullanıcı adı ve parolası gerekli.'), findsOneWidget);
    expect(vault.values['formVersion'], isNull);

    await tester.tap(find.text('API Bilgilerini Kaydet'));
    await tester.pumpAndSettle();
    await type('partner-chain', 'fixture-chain');
    await type('partner-restaurant', 'ab1c');
    await type('partner-key', 'new-user');
    await type('partner-password', 'new-pass');
    await type('partner-webhook-secret', 'new-secret');
    await tester.tap(find.text('Güvenli Kaydet'));
    await tester.pumpAndSettle();
    expect(vault.values, {
      'restaurantId': 'ab1c', 'chainId': 'fixture-chain', 'apiKey': 'new-user', 'apiSecret': 'new-pass',
      'apiBase': '', 'webhookSecret': 'new-secret', 'formVersion': partnerFormVersion});
    expect(find.textContaining('new-'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('HTTP success alone cannot verify a partner connection', () async {
    for (final (status, body, expected) in [
      (
        200,
        {
          'success': true,
          'data': {'active': true},
        },
        PartnerCheckResult.unexpected,
      ),
      (200, {'success': false}, PartnerCheckResult.authRejected),
      (302, {}, PartnerCheckResult.unexpected),
      (401, {}, PartnerCheckResult.authRejected),
      (403, {}, PartnerCheckResult.permissionDenied),
      (404, {}, PartnerCheckResult.endpointUnavailable),
      (429, {}, PartnerCheckResult.rateLimited),
      (503, {}, PartnerCheckResult.providerUnavailable),
    ]) {
      expect(
        await checkPartnerConnection(
          migros,
          migrosConfig,
          request: reply(status, body),
        ),
        expected,
        reason: 'HTTP $status',
      );
    }
    expect(
      await checkPartnerConnection(
        migros,
        migrosConfig,
        request: (uri, {required headers, form}) async =>
            throw TimeoutException('fixture'),
      ),
      PartnerCheckResult.unreachable,
    );
  });
}
