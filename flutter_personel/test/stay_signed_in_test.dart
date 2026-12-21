// Owner 2026-12-21: the APK stays signed in until Çıkış Yap. Synthetic data.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/cloud_session.dart';

class _Mem implements SessionStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async => value == null ? m.remove(key) : m[key] = value;
}

Map<String, Object?> _ok() => {'accessToken': 'jwt', 'session': {
  'status': 'ok', 'username': 'deniz', 'role': 'Personel', 'is_owner': false,
  'has_pin': true, 'grants': <String>[], 'employee_id': 5, 'permission_version': 1}};

void main() {
  final unlockPins = <String>[];
  var unlockAnswer = 200;
  var offline = false;
  final mock = MockClient((r) async {
    final name = r.url.pathSegments.last;
    if (name == 'unlock') {
      if (offline) throw http.ClientException('no route');
      unlockPins.add('${(jsonDecode(r.body) as Map)['pin']}');
      return unlockAnswer == 200
          ? http.Response(jsonEncode(_ok()), 200, headers: {'set-cookie': '__Host-nohut_rt=rt2; Path=/'})
          : http.Response(jsonEncode({'error': 'invalid_pin'}), 403);
    }
    if (name == 'login') {
      return http.Response(jsonEncode(_ok()), 200, headers: {'set-cookie': '__Host-nohut_rt=rt1; Path=/'});
    }
    if (name == 'logout') return http.Response('{"ok":true}', 200);
    return http.Response('{}', 404);
  });
  CloudLink make(_Mem store) => CloudLink(
      config: CloudConfig(base: Uri.parse('https://abc.supabase.co/functions/v1/nohut-auth'),
          supabase: Uri.parse('https://abc.supabase.co'), publishableKey: 'sb_publishable_${'x' * 24}'),
      client: 'personel', store: store, http: mock);

  test('after one sign-in a restart reopens without the PIN screen; Çıkış Yap forgets it', () async {
    final store = _Mem();
    await make(store).login('deniz', '47302');

    // App restart: new link, same secure storage.
    final again = make(store);
    await again.restore();
    expect(again.needsUnlock, true);
    expect(await again.autoUnlock(), AutoUnlock.ok);
    expect(again.signedIn, true);
    expect(unlockPins.last, '47302');

    // No network: the PIN is kept for the next try.
    offline = true;
    expect(await again.autoUnlock(), AutoUnlock.offline);
    offline = false;
    expect(await again.autoUnlock(), AutoUnlock.ok);

    // PIN changed elsewhere: forgotten once, then the PIN screen asks.
    unlockAnswer = 403;
    expect(await again.autoUnlock(), AutoUnlock.refused);
    expect(await again.autoUnlock(), AutoUnlock.none);
    unlockAnswer = 200;
    await again.unlock('47302');
    expect(await again.autoUnlock(), AutoUnlock.ok);

    await again.logout();
    final afterLogout = make(store);
    await afterLogout.restore();
    expect(afterLogout.info, isNull);
    expect(await afterLogout.autoUnlock(), AutoUnlock.none);
    expect(store.m.values.contains('47302'), false, reason: 'PIN removed on Çıkış Yap');
  });

  test('browser builds never keep the PIN', () async {
    final store = _Mem();
    final link = make(store)..rememberPin = false;
    await link.login('deniz', '47302');
    expect(store.m.values.contains('47302'), false);
    expect(await link.autoUnlock(), AutoUnlock.none);
  });
}
