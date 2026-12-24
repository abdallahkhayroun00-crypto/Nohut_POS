import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/ledger_ui.dart';
import 'package:nohut_falafel_desktop/pos_update.dart';
import 'package:nohut_falafel_desktop/ui_zoom.dart';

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
    current: current, source: source, folder: Directory('${dir.path}/u'), busy: busy ?? () => null, pause: const Duration(milliseconds: 5),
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
    // A slip is printing: it waits, then goes on; "not now" ends the wait.
    String? work = 'Fiş yazdırılıyor.';
    final waits = <String>[];
    final busy = updater(source, steps: waits, busy: () => work);
    await busy.check();
    final going = busy.install();
    while (busy.phase != PosUpdatePhase.waiting) { await Future<void>.delayed(const Duration(milliseconds: 5)); }
    expect(waits, ['found 12']);
    busy.choose(UpdateChoice.later);
    expect(await going, isFalse);
    expect(busy.phase, PosUpdatePhase.idle);
    final again = busy.install();
    while (busy.phase != PosUpdatePhase.waiting) { await Future<void>.delayed(const Duration(milliseconds: 5)); }
    work = null;
    expect(await again, isTrue);
    expect(waits.last, startsWith('launch'));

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
    // A Setup that did not go through: a day of quiet, also for a newer one.
    Map tried(int build, int hours) => {updateAttemptKey: {'build': build, 'at': now.subtract(Duration(hours: hours)).toIso8601String()}};
    expect(may(settings: tried(11, 3)), isFalse);
    expect(may(settings: tried(11, 25)), isTrue);
    expect(may(settings: tried(10, 1)), isTrue, reason: 'that one is running now');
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

  test('the Arabic news has the same versions and lines', () {
    final tr = parsePosHistory(File(posNotesAsset).readAsStringSync());
    final arText = File(posNotesArabicAsset).readAsStringSync(), ar = parsePosHistory(arText);
    expect([for (final v in ar) v.items.length], [for (final v in tr) v.items.length]);
    // Date and time of every update, the same in both (owner 2026-12-23).
    String? when(String date, String comma) => RegExp('^\\d{1,2} \\S+ 20\\d\\d$comma \\d\\d:\\d\\d(?= · )').stringMatch(date)?.replaceAll(RegExp(r'[^\d:]+'), ' ');
    for (final (i, v) in tr.indexed) {
      expect(when(v.date, ','), isNotNull, reason: v.date);
      expect(when(ar[i].date, '،'), when(v.date, ','), reason: ar[i].date);
    }
    expect(arText, isNot(matches(RegExp('[٠-٩]'))), reason: 'digits are 0-9');
  });

  testWidgets('countdown, ring and history', (tester) async {
    tester.view.physicalSize = const Size(1100, 620);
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
        for (final f in const ['Marhey-600', 'Tajawal-500']) { await (FontLoader(f.split('-').first)..addFont(rootBundle.load('assets/brand/fonts/$f.ttf'))).load(); }
        await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      });
    }
    final boundary = GlobalKey();
    Future<void> shot(String name) async {
      if (out == null) return;
      debugDisableShadows = false;
      (boundary.currentContext!.findRenderObject()!).markNeedsPaint();
      void again(RenderObject o) { o.markNeedsPaint(); o.visitChildren(again); }
      again(boundary.currentContext!.findRenderObject()!);
      await tester.pump();
      debugDisableShadows = true;
      await tester.runAsync(() async {
        final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        File('$out/$name.png').writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      });
    }
    final u = updater(FakeSource([release(12)]));
    await tester.runAsync(u.check);
    late BuildContext page;
    var worked = 0;
    await tester.pumpWidget(RepaintBoundary(key: boundary, child: MaterialApp(debugShowCheckedModeBanner: false, theme: NohutBrand.theme(), home: Scaffold(
      floatingActionButton: PosUpdateCard(updater: u),
      body: Builder(builder: (c) { page = c; return Padding(padding: const EdgeInsets.all(20), child: Column(children: [
        PosUpdateChip(updater: u), PosUpdateSetting(updater: u, onAuto: (_) {}, onAutoDownload: (_) {}),
        FilledButton(onPressed: () => worked++, child: const Text('Sipariş'))])); })))));
    Finder key(String k) => find.byKey(ValueKey(k));
    expect(key('pos-update-card'), findsNothing);
    await tester.tap(key('pos-update-chip'));
    await tester.pumpAndSettle();
    await shot('update-offer');
    // The page behind it still works.
    await tester.tap(find.text('Sipariş'));
    expect(worked, 1);

    await tester.tap(key('pos-update-download'));
    for (var i = 0; i < 40 && !u.ready; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(key('pos-update-install'), findsOneWidget);
    await tester.tap(key('pos-update-hide'));
    await tester.pumpAndSettle();
    expect(key('pos-update-card'), findsNothing);

    // The countdown: put off by work, by the button; at zero it installs.
    final started = <int>[];
    u.startCountdown(started.add, seconds: 5);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('4'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await shot('update-countdown');
    u.stopCountdown(close: true);
    await tester.pump(const Duration(seconds: 6));
    expect((started.isEmpty, u.putOffUntil), (true, null));
    u.startCountdown(started.add, seconds: 5);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(key('update-not-now'));
    await tester.pump(const Duration(seconds: 6));
    expect((started.isEmpty, u.putOffUntil != null, u.open), (true, true, false));

    u..progress = .43..phase = PosUpdatePhase.waiting..show(true);
    await tester.pump(const Duration(milliseconds: 300));
    u.phase = PosUpdatePhase.idle;
    await tester.tap(key('update-more'));
    await tester.pumpAndSettle();
    await tester.tap(key('update-skip'));
    await tester.pumpAndSettle();
    expect(skippedBuild, 12);
    expect(key('pos-update-chip'), findsNothing);
    skippedBuild = 0;

    final d = updater(FakeSource([release(12)]));
    await tester.runAsync(d.check);
    d..phase = PosUpdatePhase.downloading..progress = .43..open = true;
    await tester.pumpWidget(RepaintBoundary(key: boundary, child: MaterialApp(debugShowCheckedModeBanner: false, theme: NohutBrand.theme(), home: Scaffold(
      floatingActionButton: PosUpdateCard(updater: d),
      body: Builder(builder: (c) { page = c; return Padding(padding: const EdgeInsets.all(20), child: Column(children: [
        PosUpdateChip(updater: d), LedgerSheet(child: Material(type: MaterialType.transparency, child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const LedgerHead(title: 'Bu bilgisayar', size: 19), UiZoomSetting(save: (_) {}), const Divider(height: 1, color: Ledger.rule),
            PosUpdateSetting(updater: d, onAuto: (_) {}, onAutoDownload: (_) {})]))) ])); })))));
    await tester.pump(const Duration(milliseconds: 300));
    // The state is shown once: in the card, or small at the top.
    expect(find.textContaining('%43'), findsOneWidget);
    d.show(false);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('%43'), findsOneWidget);
    await tester.tap(key('pos-update-show'));
    await tester.pump(const Duration(milliseconds: 300));
    await shot('update-progress');

    tester.view.physicalSize = const Size(1536, 900);
    await tester.pump();
    await tester.runAsync(() async { showPosNotes(page); await Future<void>.delayed(const Duration(milliseconds: 200)); });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Yenilikler'), findsWidgets);
    expect(find.byKey(const ValueKey('pos-notes-ok')), findsOneWidget);
    expect(find.text('الجديد'), findsOneWidget);
    final turkish = tester.getCenter(find.textContaining('Yenilikler penceresi iki dilde')), arabic = tester.getCenter(find.textContaining('نافذة الجديد بلغتين'));
    expect(arabic.dx, greaterThan(turkish.dx));
    await shot('update-news');
    expect(tester.takeException(), isNull);
  });

  test('keeps the newest three copies and nothing else is deleted', () async {
    File('${dir.path}/guncelleme-oncesi/benim.sqlite3')..createSync(recursive: true);
    for (var i = 1; i <= 5; i++) {
      await copyBeforeUpdate('${dir.path}/pos.sqlite3', i, (to) => File(to).writeAsStringSync('$i'),
        now: DateTime.utc(2026, 12, i));
    }
    final names = Directory('${dir.path}/guncelleme-oncesi').listSync().map((f) => f.path.split(RegExp(r'[\\/]')).last).toList()..sort();
    expect(names.length, 4);
    expect(names.first, 'benim.sqlite3');
    expect(names[1], contains('surum3'));
  });

  test('the POS closes only once Setup runs; held back by an antivirus it stays open', () async {
    final setup = File('${dir.path}${Platform.pathSeparator}$posSetupName')..writeAsStringSync('x');
    final go = File('${dir.path}${Platform.pathSeparator}kurulum-izni.txt');
    var left = 0;
    Future<void> start({required Future<void> Function(List<String>) run, String? Function()? busy}) => PosUpdater.startSetup(setup,
      busy: busy, patience: const Duration(milliseconds: 120), look: const Duration(milliseconds: 10), run: run, leave: () => left++);
    await start(run: (a) async {
      expect(a.last, '/GO=${go.path}');
      expect(go.existsSync(), isTrue);
      Timer(const Duration(milliseconds: 40), go.deleteSync);
    });
    expect(left, 1);
    // Never started, refused, or someone began to work: nothing is left for a late Setup.
    await expectLater(start(run: (_) async {}), throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('Antivirüs'))));
    await expectLater(start(run: (_) async => throw const ProcessException('x', [])), throwsA(isA<ProcessException>()));
    await expectLater(start(run: (_) async {}, busy: () => 'x'), throwsA(isA<FormatException>()));
    expect((left, go.existsSync()), (1, false));

    // The program that opens again says so once and the button still works.
    final launched = <int>[];
    final u = PosUpdater(current: 10, source: FakeSource([release(12)]), folder: Directory('${dir.path}/u'), busy: () => null,
      copyData: (_) async {}, launch: (_) async => throw const ProcessException('x', []), onLaunch: launched.add)
      ..failedBuild = failedUpdate({'build': 12, 'at': ''}, 10);
    expect(u.problem, contains('Sürüm 12 kurulamadı'));
    await u.check();
    expect(await u.install(), isFalse);
    expect((launched.single, u.problem!.contains('Antivirüs')), (12, true));
    expect(failedUpdate({'build': 10}, 10), isNull);
  });

  test('Setup opens the POS again only when the POS started it', () {
    final iss = File('windows/installer/NohutFalafelPOS.iss').readAsStringSync();
    expect(iss, contains("{param:POSUPDATE|0}"));
    expect(iss, contains('Check: StartedByPos'));
    expect(iss, contains('ReopenAfterFailure();'));
    expect(iss, contains("{param:GO|}"));
    expect(iss, contains('if GaveUp or FilesInstalled'));
    expect(PosUpdater.setupArguments, contains('/POSUPDATE=1'));
  });

  testWidgets('chip, version row and failure', (tester) async {
    final steps = <String>[];
    final u = updater(FakeSource([release(12)], sha: 'a' * 64), steps: steps);
    await tester.pumpWidget(MaterialApp(theme: NohutBrand.theme(), home: Scaffold(body: Column(children: [
      PosUpdateChip(updater: u), PosUpdateSetting(updater: u)]))));
    expect(find.byKey(const ValueKey('pos-update-chip')), findsNothing);
    await tester.runAsync(u.check);
    await tester.pump();
    expect(find.textContaining('Yeni sürüm var: 12'), findsOneWidget);
    await tester.runAsync(u.install);
    await tester.pump();
    expect(find.textContaining('bozuk'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
