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
};
const yemeksepetiConfig = {
  'apiBase': 'https://integration-middleware.stg.restaurant-partners.com/',
  'apiKey': 'fixture+user',
  'apiSecret': 'fixture&password',
  'restaurantId': 'fixture-branch',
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

    await tester.enterText(address, migrosConfig['apiBase']!);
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
      (403, {}, PartnerCheckResult.authRejected),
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
