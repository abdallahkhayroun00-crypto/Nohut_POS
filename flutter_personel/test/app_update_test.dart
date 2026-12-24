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
import 'package:nohut_personel/news_popup.dart';
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/tr.dart' show rtl;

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

/// The `range` of every APK request, null for a whole download.
final asked = <String?>[];

http.Client net(List<Map<String, Object?>> releases, {String? sha, bool ranges = true}) => MockClient((r) async {
  if (r.url.host == 'api.github.com') {
    final size = int.parse(r.url.queryParameters['per_page']!), page = int.parse(r.url.queryParameters['page']!);
    return http.Response(jsonEncode(releases.skip((page - 1) * size).take(size).toList()), 200);
  }
  if (r.url.path.endsWith('.apk')) {
    final range = r.headers['range'];
    asked.add(range);
    if (range == null || !ranges) return http.Response.bytes(apk, 200);
    final from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
    return http.Response.bytes(apk.sublist(from), 206, headers: {'content-range': 'bytes $from-${apk.length - 1}/${apk.length}'});
  }
  final build = int.parse(RegExp(r'apk-build-(\d+)').firstMatch(r.url.path)!.group(1)!);
  return http.Response.bytes(utf8.encode(jsonEncode({'build': build, 'sha256': sha ?? '${sha256.convert(apk)}', 'bytes': apk.length,
    'notes': '22 Aralık 2026\nBirinci yenilik\nİkinci yenilik\n\n21 Aralık 2026\nEski'})), 200);
});

class FakeInstaller implements AppInstaller {
  bool allowed = true, silent = false, alerts = false, onWifi = true;
  String? problem;
  final done = <String>[];
  @override
  Future<InstallState?> status() async => (allowed: allowed, silent: silent, working: false, alerts: alerts, problem: problem);
  @override
  Future<bool> wifi() async => onWifi;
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
    asked.clear();
  });
  tearDown(() => dir.deleteSync(recursive: true));
  AppUpdater updater(List<Map<String, Object?>> releases, {String? sha, bool? available = true, bool ranges = true, int current = 10}) => AppUpdater(current: current,
    client: () => net(releases, sha: sha, ranges: ranges), installer: phone, folder: Directory('${dir.path}/u'), available: available);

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
    expect(Directory('${dir.path}/u').listSync(), isEmpty);
    await u.install();
    expect(phone.done, isEmpty);
  });

  File kept(int build) => File('${dir.path}/u/$build-${'${sha256.convert(apk)}'.substring(0, 12)}.apk');
  Future<void> begin(AppUpdater u) async {
    addTearDown(u.dispose);
    await u.start();
    for (var i = 0; i < 100 && (u.checkedAt == null || u.downloading || !u.ready && !u.waitsForWifi); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('closing the app before the install does not fetch the file again', () async {
    await begin(updater([release(12)]));
    expect((asked.length, asked.first, kept(12).existsSync()), (1, null, true));
    phone.onWifi = false; // what is here needs no Wi-Fi
    final again = updater([release(12)]);
    await begin(again);
    expect((again.ready, asked.length), (true, 1));
    await again.install();
    expect(phone.done, ['install ${apk.length}']);
    // Installed: the file goes at the next start.
    final after = updater([release(12)], current: 12);
    addTearDown(after.dispose);
    await after.start();
    expect(kept(12).existsSync(), isFalse);
    while (after.checking) { await Future<void>.delayed(const Duration(milliseconds: 5)); }
  });

  test('a cut download goes on where it stopped', () async {
    kept(12)..createSync(recursive: true)..writeAsBytesSync(apk.sublist(0, 5));
    final u = updater([release(12)]);
    await begin(u);
    expect(u.ready, isTrue);
    expect(asked, ['bytes=5-']);
    expect(kept(12).readAsBytesSync(), apk);
    // A server that sends all of it again does not make a doubled file.
    kept(12).writeAsBytesSync(apk.sublist(0, 5));
    final whole = updater([release(12)], ranges: false);
    await begin(whole);
    expect(whole.ready, isTrue);
    expect(kept(12).readAsBytesSync(), apk);
    // A damaged whole file is fetched again.
    kept(12).writeAsBytesSync(List.filled(apk.length, 0));
    final damaged = updater([release(12)]);
    await begin(damaged);
    expect((damaged.ready, asked.last), (true, null));
  });

  test('a newer version replaces the waiting file', () async {
    await begin(updater([release(12)]));
    final u = updater([release(13), release(12)]);
    await begin(u);
    expect((u.found!.build, u.ready, kept(12).existsSync(), kept(13).existsSync()), (13, true, false, true));
  });

  test('mobile data: nothing by itself, the button fetches, Wi-Fi goes on alone', () async {
    phone.onWifi = false;
    final u = updater([release(12)]);
    await u.check();
    expect((u.ready, u.waitsForWifi, u.offers, asked.length), (false, true, true, 0));
    u..setAuto(download: false)..setAuto(download: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(asked, isEmpty);
    phone.onWifi = true;
    await u.resumed();
    expect((u.ready, u.waitsForWifi), (true, false));
    phone.onWifi = false;
    final pressed = updater([release(13)]);
    await pressed.check();
    expect(pressed.megabytes, 1);
    expect(await pressed.download(), isTrue);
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

  testWidgets('a thin bar shows how far the download is', (t) async {
    phone.onWifi = false;
    const mb = 1024 * 1024;
    final u = updater([release(12)])..found = AppRelease(build: 12, apk: Uri.parse('$base/apk-build-12/Nohut.apk'), sha256: '${sha256.convert(apk)}',
      bytes: 78 * mb, news: (date: '22 Aralık 2026', items: const ['Birinci yenilik']));
    await t.runAsync(() async {
      kept(12)..createSync(recursive: true)..writeAsBytesSync(List.filled(35 * mb, 0));
      u.setAuto(download: true);
      for (var i = 0; i < 100 && !u.waitsForWifi; i++) { await Future<void>.delayed(const Duration(milliseconds: 10)); }
    });
    Widget page() => MaterialApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme, home: Scaffold(appBar: AppBar(title: const Text('Ana Sayfa')),
      body: const SizedBox.expand(), bottomNavigationBar: ListenableBuilder(listenable: u, builder: (_, _) => Directionality(
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr, child: AppUpdateCard(updater: u)))));
    await renderScreen(t, 'apk-update-bar-wifi', page(), size: const Size(360, 300));
    expect(find.text('35 / 78 MB'), findsOneWidget);
    expect(find.text('%44'), findsOneWidget);
    expect(t.getSize(find.byKey(const ValueKey('app-update-bar'))).height, lessThan(36));
    u.downloading = true;
    await renderScreen(t, 'apk-update-bar', page(), size: const Size(360, 300));
    expect(find.text('Güncelleme iniyor'), findsOneWidget);
    u.downloading = false;
    await t.tap(find.byKey(const ValueKey('app-update-bar')));
    await t.pump();
    expect(find.text('İndir (43 MB)'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('app-update-small')));
    await t.pump();
    expect(find.byKey(const ValueKey('app-update-bar')), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    u.dispose();
  });

  test('news: what is above the part seen last, the newest at the first start', () {
    final all = [for (final d in ['f', 'e', 'd', 'c', 'b', 'a']) (date: d, items: const ['x'])];
    String seen(String? last) => unseenNews(all, last).map((n) => n.date).join();
    expect([seen('f'), seen('e'), seen('d'), seen('a'), seen(null), seen('gone')], ['', 'f', 'fe', 'fedc', 'f', 'f']);
    expect(unseenNews(const [], null), isEmpty);
  });

  testWidgets('card and settings', (t) async {
    phone.onWifi = false;
    final u = updater([release(12)]);
    await t.runAsync(() async { await u.start(); await Future<void>.delayed(const Duration(milliseconds: 100)); });
    Widget page() => MaterialApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme, home: WithAppUpdate(updater: u,
      child: Scaffold(appBar: AppBar(title: const Text('Ayarlar')), body: ListView(padding: const EdgeInsets.all(16),
        children: [AppUpdateSettings(updater: u)]))));
    // The news of this version come first, once; "Tamam" gives the app free.
    await renderScreen(t, 'apk-news', page(), before: (t) async {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump();
    });
    expect(find.byKey(const ValueKey('news-popup')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('news-ok')));
    await t.pump();
    expect(find.byKey(const ValueKey('news-popup')), findsNothing);
    expect(await const FlutterSecureStorage().read(key: 'seen_news'), parseAppNews(File('assets/yenilikler.txt').readAsStringSync()).first.date);
    await renderScreen(t, 'apk-update-offer', page());
    expect(find.text('Yeni sürüm var'), findsOneWidget);
    expect(find.text('İndir (1 MB)'), findsOneWidget);
    expect(find.textContaining('Wi-Fi’ye bağlanınca'), findsOneWidget);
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
