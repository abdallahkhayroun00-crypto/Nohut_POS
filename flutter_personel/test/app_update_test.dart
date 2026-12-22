// The app's own update (owner 2026-12-22). Synthetic releases, no network.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/app_update.dart';
import 'package:nohut_personel/style.dart';

import 'visual/render_harness.dart';

const base = 'https://github.com/abdallahkhayroun00-crypto/Nohut_POS/releases/download';
final apk = utf8.encode('synthetic apk');

Map<String, Object?> release(int build, {String prefix = 'apk-build-', String host = base, bool info = true, bool draft = false}) => {
  'tag_name': '$prefix$build', 'draft': draft, 'prerelease': false,
  'assets': [
    {'name': 'Nohut.apk', 'state': 'uploaded', 'browser_download_url': '$host/apk-build-$build/Nohut.apk'},
    if (info) {'name': 'nohut-apk-update.json', 'state': 'uploaded', 'browser_download_url': '$host/apk-build-$build/nohut-apk-update.json'},
  ],
};

http.Client net(List<Map<String, Object?>> releases, {String? sha}) => MockClient((r) async {
  if (r.url.host == 'api.github.com') {
    final size = int.parse(r.url.queryParameters['per_page']!), page = int.parse(r.url.queryParameters['page']!);
    return http.Response(jsonEncode(releases.skip((page - 1) * size).take(size).toList()), 200);
  }
  if (r.url.path.endsWith('.apk')) return http.Response.bytes(apk, 200);
  final build = int.parse(RegExp(r'apk-build-(\d+)').firstMatch(r.url.path)!.group(1)!);
  return http.Response.bytes(utf8.encode(jsonEncode({'build': build, 'sha256': sha ?? '${sha256.convert(apk)}', 'bytes': apk.length,
    'notes': '22 Aralık 2026\nBirinci yenilik\nİkinci yenilik\n\n21 Aralık 2026\nEski'})), 200);
});

class FakeInstaller implements AppInstaller {
  bool allowed = true, silent = false, alerts = false;
  String? problem;
  final done = <String>[];
  @override
  Future<InstallState?> status() async => (allowed: allowed, silent: silent, working: false, alerts: alerts, problem: problem);
  @override
  Future<void> allow() async => done.add('allow');
  @override
  Future<void> install(String path) async => done.add('install ${File(path).lengthSync()}');
}

void main() {
  late Directory dir;
  late FakeInstaller phone;
  setUpAll(loadNohutFonts);
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('app-update');
    phone = FakeInstaller();
  });
  tearDown(() => dir.deleteSync(recursive: true));
  AppUpdater updater(List<Map<String, Object?>> releases, {String? sha, bool? available = true}) => AppUpdater(current: 10,
    client: () => net(releases, sha: sha), installer: phone, folder: Directory('${dir.path}/u'), available: available);

  test('only a newer complete release of this repository, never a POS one', () async {
    Future<int?> newest(List<Map<String, Object?>> r) async => (await newestAppRelease(net(r), 10))?.build;
    expect(await newest([release(10), release(9), release(99, prefix: 'pos-build-')]), isNull);
    expect(await newest([release(14, draft: true), release(13, info: false), release(12), release(11)]), 12);
    expect(await newest([release(12, host: 'https://example.com/x')]), isNull);
    // GitHub puts every POS release before the app's.
    expect(await newest([for (var i = 320; i > 0; i--) release(i, prefix: 'pos-build-'), release(12)]), 12);
    final r = (await newestAppRelease(net([release(12)]), 10))!;
    expect([r.news.date, ...r.news.items], ['22 Aralık 2026', 'Birinci yenilik', 'İkinci yenilik']);
  });

  test('fetches by itself, installs on the button, asks for the permission first', () async {
    final u = updater([release(12)]);
    await u.check();
    expect((u.ready, u.offers, phone.done.length), (true, true, 0));
    phone.allowed = false;
    await u.install();
    expect(phone.done, ['allow']);
    await u.resumed(); // came back without allowing
    expect(phone.done, ['allow']);
    phone.allowed = true;
    await u.resumed();
    expect(phone.done, ['allow', 'install ${apk.length}']);
  });

  test('a changed file is deleted, not installed', () async {
    final u = updater([release(12)], sha: 'a' * 64);
    await u.check();
    expect(u.ready, isFalse);
    expect(u.error, contains('bozuk'));
    expect(File('${dir.path}/u/Nohut.apk').existsSync(), isFalse);
    await u.install();
    expect(phone.done, isEmpty);
  });

  test('by itself only without a question and never while notices are awaited', () async {
    final u = updater([release(12)]);
    await u.check();
    await u.left();
    expect(phone.done, isEmpty, reason: 'Android would ask');
    phone..silent = true..alerts = true;
    await u.left();
    expect(phone.done, isEmpty, reason: 'order notices would stop');
    phone.alerts = false;
    u.setAuto(install: false);
    await u.left();
    expect(phone.done, isEmpty);
    u.setAuto(install: true);
    await u.left();
    await u.left();
    expect(phone.done, hasLength(1), reason: 'one try for each version');
  });

  test('switches, later and skip', () async {
    final u = updater([release(12)])..setAuto(download: false);
    await u.check();
    expect((u.ready, u.offers), (false, true));
    u.later(const Duration(hours: 1));
    expect(u.offers, isFalse);
    u.bringBack();
    u.skip();
    expect(u.offers, isFalse);
    final browser = updater([release(12)], available: false);
    await browser.check();
    expect(browser.found, isNull);
  });

  testWidgets('card and settings', (t) async {
    final u = updater([release(12)])..setAuto(download: false);
    await t.runAsync(() async { await u.start(); await Future<void>.delayed(const Duration(milliseconds: 100)); });
    Widget page() => MaterialApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme, home: WithAppUpdate(updater: u,
      child: Scaffold(appBar: AppBar(title: const Text('Ayarlar')), body: ListView(padding: const EdgeInsets.all(16),
        children: [AppUpdateSettings(updater: u)]))));
    await renderScreen(t, 'apk-update-offer', page());
    expect(find.text('Yeni sürüm var'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('app-update-more')));
    await t.pump();
    expect(find.text('•  Birinci yenilik'), findsOneWidget);
    await t.runAsync(u.download);
    await t.pump();
    expect(find.byKey(const ValueKey('app-update-install')), findsOneWidget);
    await renderScreen(t, 'apk-update-ready', page(), size: const Size(360, 720));
    await t.tap(find.byKey(const ValueKey('app-update-later')));
    await t.pump();
    expect(find.byKey(const ValueKey('app-update-card')), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    u.dispose();
  });
}
