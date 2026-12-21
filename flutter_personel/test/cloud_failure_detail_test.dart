// "Sunucuya ulaşılamadı" carries why (network, TLS, a non-JSON page), so an
// owner screenshot is enough to find the cause. Synthetic, no network.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/cloud_session.dart';

class _Mem implements SessionStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async => value == null ? m.remove(key) : m[key] = value;
}

CloudSession _s(MockClient mock) => CloudSession(base: Uri.parse('https://nohut-personel.pages.dev'), client: 'personel',
    store: _Mem(), newDeviceId: () => '2b1c9e0a-5d0f-4a4e-9b51-3f2d6a7c8e90', http: mock);

void main() {
  test('a network error is named', () async {
    lastCloudFailure = null;
    final r = await _s(MockClient((_) async => throw const SocketException('Failed host lookup'))).join('deniz', '48263');
    expect((r as AuthRefused).code, 'unavailable');
    expect(lastCloudFailure, contains('SocketException'));
  });

  test('an HTML page (not the login server) shows its HTTP status', () async {
    lastCloudFailure = null;
    final r = await _s(MockClient((_) async => http.Response('<html>Just a moment...</html>', 403))).join('deniz', '48263');
    expect((r as AuthRefused).code, 'unavailable');
    expect(lastCloudFailure, startsWith('HTTP 403: <html>'));
  });
}
