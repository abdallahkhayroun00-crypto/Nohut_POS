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
    store = PosStore(databaseFile: '${dir.path}/db');
    final auth = LocalAuth(store.authDatabase, iterations: 1000);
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
  });

  test('without the app build the old page is served as before', () async {
    Directory('${dir.path}/web').deleteSync(recursive: true);
    final r = await get('/');
    expect(r.$1, 200);
    expect(r.$2, contains('eski'));
  });
}
