// Android cloud sign-in against a fake BFF (no network, synthetic data).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/cloud_session.dart';

class MemStore implements SessionStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async => value == null ? m.remove(key) : m[key] = value;
}

const session = {'status': 'ok', 'username': 'deniz', 'role': 'Personel', 'is_owner': false, 'has_pin': true, 'grants': ['tables.view'], 'employee_id': 5};

void main() {
  late MemStore store;
  late List<http.Request> seen;
  CloudSession make(Map<String, (int, Map<String, Object?>, Map<String, String>)> script) {
    seen = [];
    final mock = MockClient((req) async {
      seen.add(req);
      final r = script[req.url.pathSegments.last] ?? (404, <String, Object?>{}, <String, String>{});
      return http.Response(jsonEncode(r.$2), r.$1, headers: r.$3);
    });
    return CloudSession(base: Uri.parse('https://nohut-personel.pages.dev'), client: 'personel', store: store, newDeviceId: () => '2b1c9e0a-5d0f-4a4e-9b51-3f2d6a7c8e90', http: mock);
  }

  setUp(() => store = MemStore());

  test('login keeps the rotated refresh cookie in the store and the access token in memory only', () async {
    final c = make({'login': (200, {'session': session, 'accessToken': 'access-synthetic-1', 'expiresIn': 3600}, {'set-cookie': '__Host-nohut_rt=refresh-synthetic-1; Path=/; Secure; HttpOnly'})});
    final r = await c.login('Deniz', '58291');
    expect(r, isA<AuthOk>());
    expect(c.accessToken, 'access-synthetic-1');
    expect(store.m['nohut.rt'], 'refresh-synthetic-1');
    expect(jsonEncode(store.m).contains('58291'), false);
    expect(jsonEncode(store.m).contains('access-synthetic-1'), false);
    expect(jsonDecode(seen.single.body)['client'], 'personel');
    expect(seen.single.headers['Origin'], 'https://nohut-personel.pages.dev');
  });

  test('in a browser the cookie stays with the browser: only a session marker is kept', () async {
    final c = make({
      'join': (202, {'pending': true}, {}),
      'join-status': (200, {'session': session, 'accessToken': 'access-web-1', 'expiresIn': 3600}, {}),
      'unlock': (403, {'error': 'auth_required'}, {}),
    })..browserCookie = true;
    expect(await c.join('Deniz', '58291'), isA<AuthPending>());
    expect(await c.hasStoredSession(), true);
    expect(await c.joinStatus('Deniz', '58291'), isA<AuthOk>());
    expect(store.m['nohut.rt'], '1');
    for (final r in seen) {
      expect(r.headers.containsKey('Cookie'), false);
      expect(r.headers.containsKey('Origin'), false);
      expect(jsonDecode(r.body)['label'], 'Web');
    }
    await c.unlock('58291');
    expect(await c.hasStoredSession(), false);
  });

  test('activate sends the normalised 6-character code and no hyphen', () async {
    final c = make({'activate': (200, {'session': session, 'accessToken': 'a', 'expiresIn': 3600}, {})});
    await c.activate('ayse', 'k7m-2p9 ', '58291');
    expect(jsonDecode(seen.single.body)['code'], 'K7M2P9');
  });

  test('unlock sends the stored cookie; a revoked session clears it', () async {
    store.m['nohut.rt'] = 'refresh-synthetic-1';
    final c = make({'unlock': (403, {'error': 'password_required'}, {})});
    final r = await c.unlock('58291');
    expect(r, isA<AuthRefused>().having((e) => e.code, 'code', 'password_required'));
    expect(seen.single.headers['Cookie'], contains('refresh-synthetic-1'));
    expect(store.m.containsKey('nohut.rt'), false);
    expect(authMessage('password_required'), contains('Kullanıcı adı ve PIN ile'));
  });

  test('device id is stable; wrong codes and network failures never throw', () async {
    final c = make({'login': (401, {'error': 'invalid_credentials'}, {})});
    final a = await c.deviceId();
    expect(await c.deviceId(), a);
    expect((await c.login('x', 'y')), isA<AuthRefused>());
    final off = CloudSession(base: Uri.parse('https://x.pages.dev'), client: 'yonetici', store: store, newDeviceId: () => a,
        http: MockClient((_) async => throw Exception('offline')));
    expect(await off.login('x', 'y'), isA<AuthRefused>().having((e) => e.code, 'code', 'unavailable'));
  });

  test('plain http bases are refused', () {
    expect(() => CloudSession(base: Uri.parse('http://x.pages.dev'), client: 'personel', store: store, newDeviceId: () => 'x'), throwsArgumentError);
  });
  test('disabled account clears the remembered session and access state', () async {
    final c = make({
      'login': (200, {'session': session, 'accessToken': 'synthetic-access'}, {'set-cookie': '__Host-nohut_rt=synthetic-refresh; Path=/; Secure; HttpOnly'}),
      'unlock': (403, {'error': 'inactive'}, {}),
    });
    expect(await c.login('deniz','58291'),isA<AuthOk>());
    expect(await c.hasStoredSession(),isTrue);
    expect(await c.unlock('58291'),isA<AuthRefused>().having((e)=>e.code,'code','inactive'));
    expect(c.accessToken,isEmpty);
    expect(await c.hasStoredSession(),isFalse);
    expect(authMessage('inactive'),contains('devre dışı'));
  });


  test('a page refresh keeps the browser tab signed in; a new tab, another person or an old token asks for the PIN', () async {
    final tab = <String, String>{};
    CloudSession page(Map<String, (int, Map<String, Object?>, Map<String, String>)> script, {Map<String, String>? inTab}) {
      final t = inTab ?? tab;
      return make(script)
        ..browserCookie = true
        ..readTab = ((k) => t[k])
        ..writeTab = ((k, v) => v == null ? t.remove(k) : t[k] = v);
    }
    final first = page({'join': (200, {'session': session, 'accessToken': 'access-web-1', 'expiresIn': 3600}, {})});
    await first.join('Deniz', '58291');
    expect(tab.values.join().contains('58291'), false, reason: 'the PIN is never stored');

    final again = page({'renew': (200, {'session': session, 'accessToken': 'access-web-2', 'expiresIn': 3600}, {})})..deviceUser = 'deniz';
    expect(again.resumePage(), true);
    expect(again.accessToken, 'access-web-1');
    expect(await again.renew(), isA<AuthOk>());
    expect(seen.single.headers['Authorization'], 'Bearer access-web-1');
    expect(again.accessToken, 'access-web-2');

    expect((page(const {}, inTab: {})..deviceUser = 'deniz').resumePage(), false);
    final kept = Map.of(tab);
    expect((page(const {}, inTab: Map.of(kept))..deviceUser = 'selma').resumePage(), false);
    final old = {for (final e in kept.entries) e.key: jsonEncode({...jsonDecode(e.value) as Map, 'at': DateTime.now().subtract(const Duration(hours: 2)).millisecondsSinceEpoch})};
    expect((page(const {}, inTab: old)..deviceUser = 'deniz').resumePage(), false);
    expect(old, isEmpty);

    again.lock();
    expect(tab, isEmpty);
  });
}
