import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/lan_auth_gate.dart';
import 'package:nohut_falafel_desktop/lan_server.dart';
import 'package:nohut_falafel_desktop/local_accounts.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

void main() {
  late Directory dir;
  late PosStore store;
  late LocalAuth auth;
  late LanAuthGate gate;
  late PosLanServer server;
  final received = <Map<String, dynamic>>[];
  const device = 'phone-device-0001-abcdef';

  setUp(() async {
    received.clear();
    dir = Directory.systemTemp.createTempSync('nohut-lan-auth');
    // Linked accounts must refer to real synthetic employee profiles.
    // Seed at creation to preserve the revision-zero assumptions in LAN tests.
    debugSeedEmployees = [
      {'id': 7, 'name': 'Ayşe', 'active': true},
      {'id': 3, 'name': 'Deniz', 'active': true},
    ];
    try {
      store = PosStore(databaseFile: '${dir.path}/db');
    } finally {
      debugSeedEmployees = null;
    }
    auth = LocalAuth(store.authDatabase, iterations: 1000);
    await auth.createUser(username: 'sahip', password: 'owner-pass-1', role: 'Yönetici', isOwner: true);
    final ayse = await auth.createUser(
        username: 'ayse', password: 'staff-pass-1', role: 'Personel', employeeId: 7);
    auth.setGrant(ayse, 'online.act', false);
    gate = LanAuthGate(auth);
    server = PosLanServer(store, port: 0, staffHtml: '<h1>P</h1>', authGate: gate,
        platformAction: (r) async {
          received.add(r);
          return {'ok': true};
        });
    await server.start();
  });
  tearDown(() async {
    await server.stop();
    server.dispose();
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<(int, Map, String?)> call(String method, String path,
      {Object? body, String? cookie, String? origin, String? bearer}) async {
    final client = HttpClient();
    try {
      final req = await client.openUrl(method, Uri.parse('http://127.0.0.1:${server.port}$path'));
      if (cookie != null) req.headers.set(HttpHeaders.cookieHeader, cookie);
      if (bearer != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
      if (origin != null) req.headers.set('origin', origin);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      return (res.statusCode, jsonDecode(text) as Map, res.headers.value(HttpHeaders.setCookieHeader));
    } finally {
      client.close(force: true);
    }
  }

  String cookieOf(String? setCookie) => setCookie!.split(';').first;

  test('with an activated staff account, individual login is on by default', () async {
    expect(auth.lanLoginRequired, true);
    expect((await call('GET', '/api/state')).$1, 401);
  });

  test('the cloud PIN opens the website for Personel and becomes the local PIN', () async {
    final asked = <String>[];
    final other = LanAuthGate(auth, cloudPin: (name, pin) async { asked.add(name); return pin == '48263'; });
    final web = PosLanServer(store, port: 0, staffHtml: '<h1>P</h1>', authGate: other);
    await web.start();
    addTearDown(() async { await web.stop(); web.dispose(); });
    Future<int> login(String name, String pin) async {
      final client = HttpClient();
      try {
        final req = await client.postUrl(Uri.parse('http://127.0.0.1:${web.port}/api/auth/login'));
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode({'username': name, 'password': pin, 'client': 'personel', 'deviceId': device}));
        final res = await req.close();
        await res.drain<void>();
        return res.statusCode;
      } finally { client.close(force: true); }
    }
    expect(await login('ayse', '11111'), 401);
    expect(await login('ayse', '48263'), 200);
    asked.clear();
    expect(await login('ayse', '48263'), 200);
    expect(asked, isEmpty, reason: 'the second time it is the local PIN');
    expect(await login('sahip', '48263'), 401, reason: 'never for the owner');
  });

  test('legacy mode keeps the shared panel working when the owner turns it off', () async {
    auth.setSetting('lan_login_required', '0');
    final (status, _, _) = await call('GET', '/api/state');
    expect(status, 200);
    final (s, session, _) = await call('GET', '/api/auth/session');
    expect(s, 200);
    expect(session['required'], false);
    expect(session['configured'], true);
    expect((session['session'] as Map)['status'], 'none');
  });

  test('required mode: login sets an HttpOnly cookie; state needs a session', () async {
    auth.setSetting('lan_login_required', '1');
    expect((await call('GET', '/api/state')).$1, 401);

    final (bad, badBody, _) = await call('POST', '/api/auth/login',
        body: {'username': 'ayse', 'password': 'wrong-pass', 'deviceId': device});
    expect(bad, 401);
    expect(badBody['error'], 'invalid_credentials');

    final (ok, body, setCookie) = await call('POST', '/api/auth/login',
        body: {'username': 'ayse', 'password': 'staff-pass-1', 'deviceId': device, 'label': 'iPhone'});
    expect(ok, 200);
    expect(setCookie, contains('HttpOnly'));
    expect(setCookie, contains('SameSite=Strict'));
    expect(jsonEncode(body), isNot(contains(cookieOf(setCookie).split('=').last)),
        reason: 'token is never in the JSON body');
    final session = body['session'] as Map;
    expect(session['username'], 'ayse');
    expect(session['employeeId'], 7);
    expect((session['grants'] as List), isNot(contains('sync.view')), reason: 'windows-only hidden');

    final cookie = cookieOf(setCookie);
    expect((await call('GET', '/api/state', cookie: cookie)).$1, 200);

    // Per-operation check: online.act was removed for this user.
    final (denied, deniedBody, _) = await call('POST', '/api/staff/platform',
        cookie: cookie, body: {'packageId': 'p', 'action': 'accept'});
    expect(denied, 403);
    expect(deniedBody['error'], 'forbidden');
    expect(received, isEmpty);

    // Logout revokes the server session and clears the cookie.
    final (_, _, cleared) = await call('POST', '/api/auth/logout', cookie: cookie);
    expect(cleared, contains('Max-Age=0'));
    expect((await call('GET', '/api/state', cookie: cookie)).$1, 401);
  });

  test('signed-in identity overrides the staffId a phone claims', () async {
    auth.setSetting('lan_login_required', '1');
    final (_, _, setCookie) = await call('POST', '/api/auth/login',
        body: {'username': 'sahip', 'password': 'owner-pass-1', 'deviceId': device});
    final ownerId = auth.users().firstWhere((u) => u['isOwner'] == true)['userId'] as String;
    expect(ownerId, isNotEmpty);
    // A linked user is always stamped with their own employee id.
    expect(LanAuthGate.withIdentity({'staffId': 3},
        const AuthContext(status: 'ok', employeeId: 7)), {'staffId': 7});
    // No session (legacy shared panel, login not required): unchanged.
    expect(LanAuthGate.withIdentity({'staffId': 3}, null), {'staffId': 3});
    // Signed in but not linked to an employee (here the owner): the phone's
    // staffId is never trusted, so the action is refused before it runs.
    final (status, body, _) = await call('POST', '/api/staff/platform',
        cookie: cookieOf(setCookie), body: {'staffId': 3, 'packageId': 'p', 'action': 'accept'});
    expect(status, 422);
    expect('${body['message']}', contains('personele bağlı değil'));
    expect(received, isEmpty);
  });

  test('Android paired-device writes obey individual login and never trust staffId', () async {
    auth.setSetting('lan_login_required', '0');
    final (ps, pb, _) = await call('POST', '/api/mobile/pair',
        body: {'pin': server.pairing.pin, 'deviceName': 'Test Android'});
    expect(ps, 200, reason: '$pb');
    final token = pb['token'] as String;
    final order = {'requestId': 'mobile-order-0001', 'expectedRevision': 0, 'staffId': 1,
      'source': 'Masa', 'table': 1, 'lines': []};
    // Legacy shared mode (owner has not required login): the domain decides.
    final (legacy, _, _) = await call('POST', '/api/mobile/orders', bearer: token, body: order);
    expect(legacy, isNot(401));
    // With Bireysel giriş zorunlu, a paired device alone is not a person.
    auth.setSetting('lan_login_required', '1');
    final (noSession, nb, _) = await call('POST', '/api/mobile/orders', bearer: token, body: order);
    expect(noSession, 401, reason: '$nb');
    // A session that is not linked to an employee cannot pick one.
    final (_, _, setCookie) = await call('POST', '/api/auth/login',
        body: {'username': 'sahip', 'password': 'owner-pass-1', 'deviceId': device});
    final (unlinked, ub, _) = await call('POST', '/api/mobile/orders', bearer: token,
        cookie: cookieOf(setCookie), body: order);
    expect(unlinked, 422);
    expect('${ub['message']}', contains('personele bağlı değil'));
    expect(asMaps(store.read().data['orders']), isEmpty);
  });

  test('Android Kabul Et / Hazır: paired device reaches the laptop handler, identity enforced', () async {
    auth.setSetting('lan_login_required', '0');
    final (_, pb, _) = await call('POST', '/api/mobile/pair',
        body: {'pin': server.pairing.pin, 'deviceName': 'Test Android'});
    final token = pb['token'] as String;
    final (noToken, _, _) = await call('POST', '/api/mobile/platform',
        body: {'packageId': 'p', 'action': 'accept'});
    expect(noToken, 401);
    final (ok, ob, _) = await call('POST', '/api/mobile/platform', bearer: token,
        body: {'staffId': 3, 'packageId': 'p', 'action': 'accept'});
    expect(ok, isNot(401), reason: '$ob');
    expect(received.single['action'], 'accept');
    expect(received.single['staffId'], 3, reason: 'legacy shared mode keeps the picker');
    received.clear();
    auth.setSetting('lan_login_required', '1');
    final (needsLogin, _, _) = await call('POST', '/api/mobile/platform', bearer: token,
        body: {'packageId': 'p', 'action': 'accept'});
    expect(needsLogin, 401);
    expect(received, isEmpty);
  });

  test('no QR, no password: username + PIN signs in and pairs the phone; nothing pairs without a session', () async {
    final deniz = await auth.createUser(username: 'deniz', password: '58291', role: 'Personel', employeeId: 3);
    expect(deniz, isNotEmpty);
    expect(() => auth.createUser(username: 'weak', password: '1234', role: 'Personel'), throwsA(isA<LocalAuthException>()),
        reason: 'a PIN has 5 digits; any 5 are allowed (owner 2026-12-19)');
    auth.setSetting('lan_login_required', '1');
    // No session: pairing without the 6-digit code is refused.
    final (noSession, _, _) = await call('POST', '/api/mobile/pair', body: {'deviceName': 'Test Android'});
    expect(noSession, 401);
    // A wrong PIN does not sign in.
    final (bad, _, _) = await call('POST', '/api/auth/login',
        body: {'username': 'deniz', 'password': '00001', 'deviceId': device});
    expect(bad, 401);
    final (ok, _, setCookie) = await call('POST', '/api/auth/login',
        body: {'username': 'deniz', 'password': '58291', 'deviceId': device, 'label': 'Android'});
    expect(ok, 200);
    final (ps, pb, _) = await call('POST', '/api/mobile/pair',
        cookie: cookieOf(setCookie), body: {'deviceName': 'Test Android'});
    expect(ps, 200, reason: '$pb');
    expect((pb['token'] as String).length, greaterThan(32));
    expect(pb['serverId'], server.pairing.serverId);
    // The new device token opens the phone API.
    auth.setSetting('lan_login_required', '0');
    final (boot, _, _) = await call('GET', '/api/mobile/bootstrap', bearer: pb['token'] as String);
    expect(boot, 200);
    // The old 6-digit code still works (no QR needed to type it) and is single use.
    final (cs, cb, _) = await call('POST', '/api/mobile/pair',
        body: {'pin': server.pairing.pin, 'deviceName': 'Code Android'});
    expect(cs, 200, reason: '$cb');
  });

  test('Android bootstrap follows required login; staff session opens it', () async {
    auth.setSetting('lan_login_required', '0');
    final (_, pb, _) = await call('POST', '/api/mobile/pair',
        body: {'pin': server.pairing.pin, 'deviceName': 'Test Android'});
    final token = pb['token'] as String;
    final (open, _, _) = await call('GET', '/api/mobile/bootstrap', bearer: token);
    expect(open, 200);
    auth.setSetting('lan_login_required', '1');
    final (closed, cb, _) = await call('GET', '/api/mobile/bootstrap', bearer: token);
    expect(closed, 401);
    expect(cb['error'], 'auth_required');
    final (_, _, setCookie) = await call('POST', '/api/auth/login',
        body: {'username': 'ayse', 'password': 'staff-pass-1', 'deviceId': device});
    final (signed, sb, _) = await call('GET', '/api/mobile/bootstrap', bearer: token, cookie: cookieOf(setCookie));
    expect(signed, 200, reason: '$sb');
  });

  test('cross-origin auth requests and repeated failures are refused', () async {
    final (cross, _, _) = await call('POST', '/api/auth/login', origin: 'http://evil.example',
        body: {'username': 'ayse', 'password': 'staff-pass-1', 'deviceId': device});
    expect(cross, 403);
    for (var i = 0; i < LanAuthGate.maxFailuresPerIp; i++) {
      await call('POST', '/api/auth/login',
          body: {'username': 'nobody$i', 'password': 'wrong-pass', 'deviceId': device});
    }
    final (throttled, _, _) = await call('POST', '/api/auth/login',
        body: {'username': 'ayse', 'password': 'staff-pass-1', 'deviceId': device});
    expect(throttled, 429);
  });

  test('idle lock: polling does not count as activity; PIN unlocks', () async {
    var now = DateTime.utc(2026, 11, 27, 12);
    final a = LocalAuth(store.authDatabase, iterations: 1000, clock: () => now);
    final g = LanAuthGate(a, clock: () => now);
    a.setSetting('lan_login_required', '1');
    final login = await g.handle('POST', 'login',
        {'username': 'ayse', 'password': 'staff-pass-1', 'deviceId': device}, ip: '10.0.0.2');
    final token = login.setToken!;
    expect((await g.handle('POST', 'pin', {'pin': '48291'}, token: token, ip: '10.0.0.2')).status, 200);
    for (var i = 0; i < 40; i++) {
      now = now.add(const Duration(minutes: 1));
      g.guard(token: token, client: 'personel', operation: 'tables.view', touch: false);
    }
    final locked = g.guard(token: token, client: 'personel', operation: 'tables.view', touch: false);
    expect(locked.status, 401);
    expect(locked.error, 'locked');
    final wrong = await g.handle('POST', 'unlock', {'pin': '00001'}, token: token, ip: '10.0.0.2');
    expect(wrong.body['error'], 'invalid_pin');
    final unlocked = await g.handle('POST', 'unlock', {'pin': '48291'}, token: token, ip: '10.0.0.2');
    expect(unlocked.status, 200);
    expect(g.guard(token: token, client: 'personel', operation: 'tables.view').allowed, true);
  });

  test('PIN change later needs the password; a wrong one is refused and throttled like login', () async {
    var now = DateTime.utc(2026, 11, 27, 12);
    final a = LocalAuth(store.authDatabase, iterations: 1000, clock: () => now);
    final g = LanAuthGate(a, clock: () => now);
    final login = await g.handle('POST', 'login',
        {'username': 'ayse', 'password': 'staff-pass-1', 'deviceId': device}, ip: '10.0.0.2');
    final token = login.setToken!;
    expect((await g.handle('POST', 'pin', {'pin': '48291'}, token: token, ip: '10.0.0.2')).status, 200);
    now = now.add(const Duration(minutes: 10));
    final bare = await g.handle('POST', 'pin', {'pin': '37162'}, token: token, ip: '10.0.0.2');
    expect(bare.body['error'], 'password_required');
    final wrong = await g.handle('POST', 'pin', {'pin': '37162', 'password': 'nope'}, token: token, ip: '10.0.0.2');
    expect(wrong.body['error'], 'invalid_credentials');
    expect(wrong.status, 403); // the session stays; the page keeps the PIN form
    final ok = await g.handle('POST', 'pin', {'pin': '37162', 'password': 'staff-pass-1'}, token: token, ip: '10.0.0.2');
    expect(ok.status, 200);
  });

  test('action to operation mapping is decided on the server', () {
    expect(LanAuthGate.operationForAction({'action': 'pay'}), 'payments.take');
    expect(LanAuthGate.operationForAction({'action': 'move'}), 'orders.move');
    expect(LanAuthGate.operationForAction({'action': 'printProductPayment'}), 'receipts.print');
    expect(LanAuthGate.operationForAction({'action': 'printOrder'}), 'receipts.print');
    expect(LanAuthGate.operationForAction({'action': 'whatever'}), 'orders.edit');
    expect(LanAuthGate.tokenFrom(cookie: 'a=b; nohut_lan=xyz'), 'xyz');
    // Personel and Yönetim browser apps keep separate sessions on one phone.
    const both = 'nohut_lan=staff; nohut_lan_y=owner';
    expect(LanAuthGate.tokenFrom(cookie: both), 'staff');
    expect(LanAuthGate.tokenFrom(cookie: both, client: 'yonetici'), 'owner');
    expect(LanAuthGate.tokenFrom(cookie: 'nohut_lan=staff', client: 'yonetici'), isNull);
    expect(LanAuthGate.cookieHeader('t', client: 'yonetici'), startsWith('nohut_lan_y=t;'));
    expect(LanAuthGate.tokenFrom(authorization: 'Bearer pairing-token'), isNull);
  });

  test('İlk Aktivasyon over LAN signs the person in with a cookie', () async {
    final ayse = auth.users().firstWhere((u) => u['username'] == 'ayse')['userId'] as String;
    final issued = await auth.issueActivation(ayse);
    final (bad, badBody, _) = await call('POST', '/api/auth/activate', body: {
      'username': 'ayse', 'code': 'AAAA-AAAA', 'password': 'ayse-yeni-sifre', 'pin': '48207',
      'deviceId': 'android-aaaaaaaaaaaaaaaa', 'client': 'personel'});
    expect(bad, 403);
    expect(badBody['error'], 'invalid_activation');
    final (ok, body, setCookie) = await call('POST', '/api/auth/activate', body: {
      'username': 'ayse', 'code': issued.code, 'password': 'ayse-yeni-sifre', 'pin': '48207',
      'deviceId': 'android-aaaaaaaaaaaaaaaa', 'client': 'personel', 'label': 'Android Personel'});
    expect(ok, 200, reason: '$body');
    expect((body['session'] as Map)['employeeId'], 7);
    final (s, session, _) = await call('GET', '/api/auth/session', cookie: cookieOf(setCookie));
    expect(s, 200);
    expect((session['session'] as Map)['status'], 'ok');
  });
}
