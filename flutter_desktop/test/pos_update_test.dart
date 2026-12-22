import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/pos_update.dart';

const base = 'https://github.com/abdallahkhayroun00-crypto/Nohut_POS/releases/download';
final setupBytes = utf8.encode('synthetic setup');

Map<String, Object?> release(int build, {bool draft = false, String host = base, bool manifest = true}) => {
  'tag_name': 'pos-build-$build', 'draft': draft, 'prerelease': false,
  'assets': [
    {'name': posSetupName, 'state': 'uploaded', 'browser_download_url': '$host/pos-build-$build/$posSetupName'},
    if (manifest) {'name': 'nohut-pos-update.json', 'state': 'uploaded',
      'browser_download_url': '$host/pos-build-$build/nohut-pos-update.json'},
  ],
};

class FakeSource implements PosUpdateSource {
  FakeSource(this.releases, {this.sha, this.fail});
  final List<Map<String, Object?>> releases;
  final String? sha;
  Object? fail;
  int downloads = 0;
  @override
  Future<Object?> json(Uri url) async {
    if (fail != null) throw fail!;
    if (url.host == 'api.github.com') return releases;
    final build = int.parse(RegExp(r'pos-build-(\d+)').firstMatch(url.path)!.group(1)!);
    return {'build': build, 'sha256': sha ?? '${sha256.convert(setupBytes)}', 'bytes': setupBytes.length,
      'notes': '22 Aralık 2026\n- Birinci yenilik\nİkinci yenilik\n'};
  }
  @override
  Future<void> download(Uri url, File to, void Function(int) progress) async {
    downloads++;
    to.writeAsBytesSync(setupBytes);
    progress(setupBytes.length);
  }
}

void main() {
  late Directory dir;
  var skippedBuild = 0;
  setUp(() => dir = Directory.systemTemp.createTempSync('pos-update'));
  tearDown(() { if (dir.existsSync()) dir.deleteSync(recursive: true); });

  PosUpdater updater(FakeSource source, {List<String>? steps, String? Function()? busy, int current = 10}) => PosUpdater(
    current: current, source: source, folder: Directory('${dir.path}/u'), busy: busy ?? () => null,
    copyData: (b) async => steps?.add('copy $b'), launch: (f) async => steps?.add('launch ${f.lengthSync()}'),
    skipped: () => skippedBuild, onSkip: (b) => skippedBuild = b,
    onFound: (r) => steps?.add('found ${r.build}'));

  test('finds the newest complete release of this repository only', () async {
    Future<int?> newest(List<Map<String, Object?>> r) async => (await newestPosRelease(FakeSource(r), 10))?.build;
    expect(await newest([{'tag_name': 'v2.0.0', 'assets': []}, release(12), release(14), release(9)]), 14);
    expect(await newest([release(10), release(8)]), isNull);
    expect(await newest([release(12), release(15, draft: true), release(16, manifest: false),
      release(17, host: 'https://example.com/x')]), 12);
    final r = await newestPosRelease(FakeSource([release(12)]), 10);
    expect(r!.date, '22 Aralık 2026');
    expect(r.notes, ['Birinci yenilik', 'İkinci yenilik']);
  });

  test('downloads, checks, copies the data, then starts Setup', () async {
    final steps = <String>[];
    final u = updater(FakeSource([release(12)]), steps: steps);
    await u.check();
    await u.check();
    expect(steps, ['found 12']);
    expect(await u.install(), isTrue);
    expect(steps, ['found 12', 'copy 10', 'launch ${setupBytes.length}']);
  });

  test('a changed file, a busy POS, no network and a developer build install nothing', () async {
    final steps = <String>[];
    final bad = updater(FakeSource([release(12)], sha: 'a' * 64), steps: steps);
    await bad.check();
    expect(await bad.install(), isFalse);
    expect(bad.error, contains('bozuk'));
    expect(File('${dir.path}/u/$posSetupName').existsSync(), isFalse);

    final source = FakeSource([release(12)]);
    final busy = updater(source, steps: steps, busy: () => 'Fiş yazdırılıyor.');
    await busy.check();
    expect(await busy.install(), isFalse);
    expect(source.downloads, 0);

    final offline = updater(FakeSource([], fail: const SocketException('x')));
    await offline.check();
    expect(offline.error, contains('İnternete'));
    expect(offline.phase, PosUpdatePhase.idle);

    final dev = updater(source, current: 0);
    await dev.check();
    expect(dev.available, isNull);
    expect(steps.where((s) => !s.startsWith('found')), isEmpty);
  });

  test('by itself: fetched once in the background, installed only in a quiet moment', () async {
    final source = FakeSource([release(12)]), steps = <String>[];
    var auto = true, skipped = 0;
    final u = PosUpdater(current: 10, source: source, folder: Directory('${dir.path}/u'), busy: () => null,
      automatic: () => auto, skipped: () => skipped, copyData: (b) async => steps.add('copy'), launch: (f) async => steps.add('launch'));
    await u.check();
    await u.check();
    expect((u.ready, u.phase, source.downloads), (true, PosUpdatePhase.idle, 1));

    final now = DateTime(2026, 12, 22, 15), quiet = now.subtract(const Duration(minutes: 6));
    bool may({Map? settings, DateTime? touch, bool free = true, DateTime? off}) { u.putOffUntil = off; return mayUpdateNow(updater: u, settings: settings,
      now: now, lastTouch: touch ?? quiet, screenFree: free); }
    expect(may(), isTrue);
    expect(may(settings: {autoUpdateKey: false}), isFalse);
    expect(may(settings: {autoUpdateTriedKey: 12}), isFalse);
    expect(may(touch: now.subtract(const Duration(minutes: 1))), isFalse);
    expect(may(free: false), isFalse);
    expect(may(off: now.add(const Duration(minutes: 20))), isFalse);
    expect(may(off: now), isTrue);
    skipped = 12;
    expect((may(), u.isSkipped), (false, true));
    skipped = 11; // An older one was skipped.
    expect(may(), isTrue);

    // The file was swapped while it waited: fetched again, never run as it is.
    File('${dir.path}/u/$posSetupName').writeAsStringSync('something else');
    expect(await u.install(), isTrue);
    expect(source.downloads, 2);
    expect(steps, ['copy', 'launch']);

    auto = false;
    final off = PosUpdater(current: 10, source: source, folder: Directory('${dir.path}/v'), busy: () => null,
      automatic: () => auto, copyData: (_) async {}, launch: (_) async {});
    await off.check();
    expect((off.ready, off.available?.build), (false, 12));
  });

  test('the news file keeps every version, newest first', () {
    final all = parsePosHistory(File('assets/yenilikler.txt').readAsStringSync());
    expect(all.length, greaterThan(1));
    expect(parsePosNotes(File('assets/yenilikler.txt').readAsStringSync()).items, all.first.items);
    expect(all.every((v) => v.date.isNotEmpty && v.items.isNotEmpty), isTrue);
  });

  testWidgets('countdown, ring and history', (tester) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final out = Platform.environment['NOHUT_RENDER_DIR'];
    if (out != null) {
      await tester.runAsync(() async {
        for (final (family, files) in [(NohutBrand.bodyFont, ['Barlow-Regular', 'Barlow-Bold']), (NohutBrand.headingFont, ['BreeSerif-Regular'])]) {
          final l = FontLoader(family);
          for (final f in files) { l.addFont(rootBundle.load('assets/brand/fonts/$f.ttf')); }
          await l.load();
        }
        await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      });
    }
    final boundary = GlobalKey();
    Future<void> shot(String name) async {
      if (out == null) return;
      await tester.runAsync(() async {
        final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        File('$out/$name.png').writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      });
    }
    final u = updater(FakeSource([release(12)]));
    await tester.runAsync(u.check);
    late BuildContext page;
    await tester.pumpWidget(RepaintBoundary(key: boundary, child: MaterialApp(theme: NohutBrand.theme(), home: Scaffold(
      body: Builder(builder: (c) { page = c; return Padding(padding: const EdgeInsets.all(20), child: Column(children: [
        PosUpdateChip(updater: u), PosUpdateSetting(updater: u, onAuto: (_) {}, onAutoDownload: (_) {})])); })))));
    UpdateChoice? answer;
    askAutoUpdate(page, u.available!, seconds: 5).then((v) => answer = v);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('4'), findsOneWidget);
    await shot('update-countdown');
    await tester.tap(find.byKey(const ValueKey('auto-update-later')));
    await tester.pumpAndSettle();
    expect(answer, UpdateChoice.later);
    askAutoUpdate(page, u.available!, seconds: 3).then((v) => answer = v);
    for (var i = 0; i < 6; i++) { await tester.pump(const Duration(seconds: 1)); }
    expect(answer, UpdateChoice.install);
    await tester.pumpAndSettle();

    // Download only: the window stays, then offers to install.
    showPosUpdate(page, u);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pos-update-download')));
    for (var i = 0; i < 40 && !u.ready; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(u.ready, isTrue);
    expect(find.text('Şimdi Kur'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('update-more')));
    await tester.pumpAndSettle();
    await shot('update-offer');
    await tester.tap(find.byKey(const ValueKey('update-skip')));
    await tester.pumpAndSettle();
    expect(skippedBuild, 12);
    expect(find.byKey(const ValueKey('pos-update-chip')), findsNothing);
    skippedBuild = 0;

    u.progress = .43;
    u.phase = PosUpdatePhase.downloading;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    u.notifyListeners();
    showPosUpdateProgress(page, u);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('İndiriliyor %43'), findsOneWidget);
    expect(find.byKey(const ValueKey('update-ring-label')), findsOneWidget);
    await shot('update-progress');
    Navigator.of(page).pop();
    u.phase = PosUpdatePhase.idle;
    await tester.pump(const Duration(milliseconds: 500));

    await tester.runAsync(() async { showPosNotes(page); await Future<void>.delayed(const Duration(milliseconds: 200)); });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Yenilikler'), findsWidgets);
    expect(find.byKey(const ValueKey('pos-notes-ok')), findsOneWidget);
    await shot('update-news');
    expect(tester.takeException(), isNull);
  });

  test('keeps the newest three copies and nothing else is deleted', () async {
    File('${dir.path}/guncelleme-oncesi/benim.sqlite3')..createSync(recursive: true);
    for (var i = 1; i <= 5; i++) {
      await copyBeforeUpdate('${dir.path}/pos.sqlite3', i, (to) => File(to).writeAsStringSync('$i'),
        now: DateTime.utc(2026, 12, i));
    }
    final names = Directory('${dir.path}/guncelleme-oncesi').listSync().map((f) => f.path.split('/').last).toList()..sort();
    expect(names.length, 4);
    expect(names.first, 'benim.sqlite3');
    expect(names[1], contains('surum3'));
  });

  test('Setup opens the POS again only when the POS started it', () {
    final iss = File('windows/installer/NohutFalafelPOS.iss').readAsStringSync();
    expect(iss, contains("{param:POSUPDATE|0}"));
    expect(iss, contains('Check: StartedByPos'));
    expect(iss, contains('ReopenAfterFailure();'));
    expect(PosUpdater.setupArguments, contains('/POSUPDATE=1'));
  });

  testWidgets('chip, question, progress and failure', (tester) async {
    final steps = <String>[];
    final u = updater(FakeSource([release(12)], sha: 'a' * 64), steps: steps);
    await tester.pumpWidget(MaterialApp(theme: NohutBrand.theme(), home: Scaffold(body: Column(children: [
      PosUpdateChip(updater: u), PosUpdateSetting(updater: u)]))));
    expect(find.byKey(const ValueKey('pos-update-chip')), findsNothing);
    await tester.runAsync(u.check);
    await tester.pump();
    expect(find.textContaining('Yeni sürüm var: 12'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pos-update-chip')));
    await tester.pumpAndSettle();
    expect(find.text('Birinci yenilik'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pos-update-confirm')));
    for (var i = 0; i < 40 && u.error == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('pos-update-error')), findsOneWidget);
    await tester.tap(find.text('Kapat'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
