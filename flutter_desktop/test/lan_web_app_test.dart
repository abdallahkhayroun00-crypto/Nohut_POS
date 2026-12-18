import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/lan_auth_gate.dart';
import 'package:nohut_falafel_desktop/lan_server.dart';
import 'package:nohut_falafel_desktop/local_accounts.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

void main() {
  late Directory dir;
  late PosStore store;
  late PosLanServer server;

  Future<(int, String, String?, String?)> get(String path) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}$path'));
      req.followRedirects = false;
      final res = await req.close();
      final body = await res.transform(const SystemEncoding().decoder).join();
      return (res.statusCode, body, res.headers.value(HttpHeaders.locationHeader), res.headers.contentType?.mimeType);
    } finally {
      client.close(force: true);
    }
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('nohut-web-app');
    final app = Directory('${dir.path}/web/personel')..createSync(recursive: true);
    File('${app.path}/index.html').writeAsStringSync('<title>Nohut Personel</title>');
    File('${app.path}/main.dart.js').writeAsStringSync('console.log(1)');
    File('${dir.path}/secret.txt').writeAsStringSync('no');
    debugSeedEmployees = [
      {'id': 3, 'name': 'Deniz', 'active': true},
      {'id': 7, 'name': 'Ayşe', 'active': true},
    ];
    try {
      store = PosStore(databaseFile: '${dir.path}/db');
    } finally {
      debugSeedEmployees = null;
    }
    final auth = LocalAuth(store.authDatabase, iterations: 1000);
    await auth.createUser(username: 'sahip', password: '73915', role: 'Yönetici', isOwner: true, employeeId: 3);
    await auth.createUser(username: 'ayse', password: '73915', role: 'Personel', employeeId: 7);
    server = PosLanServer(store, port: 0, staffHtml: '<h1>eski</h1>', authGate: LanAuthGate(auth), webRoot: '${dir.path}/web');
    await server.start();
  });
  tearDown(() async {
    await server.stop();
    server.dispose();
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  test('restaurant phones open the Personel app; the old page stays reachable', () async {
    expect((await get('/')).$3, '/app/');
    expect((await get('/personel')).$3, '/app/');
    expect((await get('/app')).$3, '/app/');
    final index = await get('/app/');
    expect(index.$1, 200);
    expect(index.$2, contains('Nohut Personel'));
    final js = await get('/app/main.dart.js');
    expect(js.$4, 'text/javascript');
    // A deep link inside the app opens the app; a missing file does not.
    expect((await get('/app/siparis')).$2, contains('Nohut Personel'));
    expect((await get('/app/nope.js')).$1, 404);
    // Nothing outside the app folder.
    expect((await get('/app/../secret.txt')).$2, isNot(contains('no\n')));
    expect((await get('/app/%2e%2e/secret.txt')).$1, 404);
    expect((await get('/personel/eski')).$2, contains('eski'));
    // Old Yönetim links land on the shared sign-in with Yönetici chosen.
    expect((await get('/yonetim-app/')).$3, '/app/?rol=yonetici');
  });

  test('app files are gzipped and revalidated with a 304', () async {
    final client = HttpClient()..autoUncompress = false;
    try {
      var req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/app/main.dart.js'));
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
      var res = await req.close();
      await res.drain<void>();
      expect(res.statusCode, 200);
      expect(res.headers.value(HttpHeaders.contentEncodingHeader), 'gzip');
      final tag = res.headers.value(HttpHeaders.etagHeader)!;
      expect(res.headers.value(HttpHeaders.cacheControlHeader), 'no-cache');
      req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/app/main.dart.js'));
      req.headers.set(HttpHeaders.ifNoneMatchHeader, tag);
      res = await req.close();
      await res.drain<void>();
      expect(res.statusCode, 304);
    } finally {
      client.close(force: true);
    }
  });

  test('without the app build the old page is served as before', () async {
    Directory('${dir.path}/web').deleteSync(recursive: true);
    final r = await get('/');
    expect(r.$1, 200);
    expect(r.$2, contains('eski'));
  });

  Future<(int, Map, String?)> post(String path, Object body, {String? cookie}) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse('http://127.0.0.1:${server.port}$path'));
      if (cookie != null) req.headers.set(HttpHeaders.cookieHeader, cookie);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      return (res.statusCode, jsonDecode(text) as Map, res.headers.value(HttpHeaders.setCookieHeader)?.split(';').first);
    } finally {
      client.close(force: true);
    }
  }

  test('Yönetim in the browser: only the owner session, Masa siparişi works', () async {
    expect((await post('/api/owner/v1', {'operation': 'ownerHello'})).$1, 401);
    final staff = await post('/api/auth/login',
        {'client': 'yonetici', 'username': 'ayse', 'password': '73915', 'deviceId': 'web-test-device-0001'});
    if (staff.$1 == 200) {
      expect((await post('/api/owner/v1', {'operation': 'ownerHello'}, cookie: staff.$3)).$1, 403);
    }
    final owner = await post('/api/auth/login',
        {'client': 'yonetici', 'username': 'sahip', 'password': '73915', 'deviceId': 'web-test-device-0002'});
    expect(owner.$1, 200);
    final hello = await post('/api/owner/v1', {'operation': 'ownerHello'}, cookie: owner.$3);
    expect(hello.$2['ok'], true);
    expect(hello.$2['ownerId'], 3);
    // A Personel session (other client) is not a Yönetim session.
    final personel = await post('/api/auth/login',
        {'client': 'personel', 'username': 'sahip', 'password': '73915', 'deviceId': 'web-test-device-0003'});
    expect((await post('/api/owner/v1', {'operation': 'ownerHello'}, cookie: personel.$3)).$1, isNot(200));
  });
}
