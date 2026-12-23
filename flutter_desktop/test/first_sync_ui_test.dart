// Ayarlar › Bulut & Senkronizasyon: the four gated steps against the
// in-memory agent server, with an optional render (NOHUT_RENDER_DIR).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/agent_provisioning.dart';
import 'package:nohut_falafel_desktop/backup_container.dart';
import 'package:nohut_falafel_desktop/backup_service.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/first_sync_ui.dart';
import 'package:nohut_falafel_desktop/initial_sync.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/sync_outbox.dart';
import 'package:sqlite3/sqlite3.dart';

import 'initial_sync_test.dart' show FakeAgentServer;
import 'support/synthetic_pos.dart';

final boundary = GlobalKey();

Future<void> shot(WidgetTester t, String name) async {
  final dir = Platform.environment['NOHUT_RENDER_DIR'];
  if (dir == null) return;
  await t.runAsync(() async {
    final image = await (boundary.currentContext!.findRenderObject() as RenderRepaintBoundary)
        .toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  late Directory dir;
  late PosStore store;
  late Database db;
  late FakeAgentServer server;
  var backups = 0;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nohut-first-sync-ui');
    store = PosStore(databaseFile: '${dir.path}/db');
    store.replace(buildSyntheticState(30), store.read().revision);
    db = sqlite3.open('${dir.path}/db');
    server = FakeAgentServer();
    backups = 0;
  });
  tearDown(() {
    db.dispose();
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  FirstSyncController controller({bool connected = true, bool requireCloudAuthority = false}) => FirstSyncController(
    requireCloudAuthority: requireCloudAuthority,
    db: db, store: store,
    backup: () async {
      backups++;
      final rev = store.read().revision;
      return BackupRunResult(ok: true, message: 'ok', manifest: BackupManifest(
        backupId: 'synthetic-$backups', createdAt: '2026-11-28T09:00:00Z', revision: rev,
        appVersion: 'test', tableCounts: const {}, orderCount: 0, bytesUncompressed: 1,
        sha256Uncompressed: '0' * 64));
    },
    transport: () async => connected ? server : null,
  );

  Future<void> mount(WidgetTester t, FirstSyncController c) async {
    t.view.physicalSize = const Size(900, 1300);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    if (Platform.environment['NOHUT_RENDER_DIR'] != null) {
      await t.runAsync(() async {
        final body = FontLoader(NohutBrand.bodyFont)
          ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
          ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
        final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        final head = FontLoader(NohutBrand.headingFont)
          ..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
        await Future.wait([body.load(), icons.load(), head.load()]);
      });
    }
    await t.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false, theme: NohutBrand.theme(),
      home: RepaintBoundary(key: boundary, child: Scaffold(body: SingleChildScrollView(
        padding: const EdgeInsets.all(24), child: FirstSyncPanel(controller: c))))));
    await t.pumpAndSettle();
  }

  testWidgets('prepare → freeze → backup + send → active; nothing sent before Başlat', (t) async {
    final c = controller();
    await mount(t, c);
    expect(c.connected, isTrue);
    await shot(t, 'first-sync-1-connected');

    await t.tap(find.byKey(const ValueKey('first-sync-prepare')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('first-sync-cat-typed_order')), findsOneWidget);
    expect(find.byKey(const ValueKey('first-sync-rejected')), findsOneWidget,
        reason: 'synthetic TGO rows lack provider ids and are listed');
    await shot(t, 'first-sync-2-prepared');

    await t.tap(find.byKey(const ValueKey('first-sync-freeze')));
    await t.pumpAndSettle();
    expect(c.planOpen, isTrue);
    expect(server.calls.where((x) => x != 'status'), isEmpty);
    expect(backups, 0);
    await shot(t, 'first-sync-3-frozen');

    await t.tap(find.byKey(const ValueKey('first-sync-start')));
    await t.pumpAndSettle();
    expect(backups, 1);
    expect(c.active, isTrue, reason: c.message);
    expect(server.migrations.values.single['status'], 'active');
    expect(find.byKey(const ValueKey('first-sync-message')), findsOneWidget);
    expect(c.message, contains('tamamlandı'));
    await shot(t, 'first-sync-4-active');
  });

  testWidgets('orphaned remote migration refuses a replacement freeze', (t) async {
    await server.begin(migrationId: 'remote-plan', snapshotRevision: 1, snapshotSeq: 0,
        manifestSha256: '0' * 64, backupVerified: true);
    server.calls.clear();
    final c = controller();
    await mount(t, c);
    await t.tap(find.byKey(const ValueKey('first-sync-one-click')));
    await t.pumpAndSettle();
    expect(c.planOpen, isFalse);
    expect(backups, 0);
    expect(c.message, contains('Bulutta farklı bir ilk senkronizasyon'));
    expect(server.calls.every((x) => x == 'status'), isTrue);
    expect(server.migrations['remote-plan']!['status'], 'uploading');
  });

  testWidgets('not enrolled: honest message, no send button path', (t) async {
    final c = controller(connected: false);
    await mount(t, c);
    expect(find.textContaining('kayıtlı değil'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('first-sync-prepare')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('first-sync-freeze')));
    await t.pumpAndSettle();
    final start = t.widget<FilledButton>(find.byKey(const ValueKey('first-sync-start')));
    expect(start.onPressed, isNull);
    expect(server.calls, isEmpty);
    await t.tap(find.byKey(const ValueKey('first-sync-cancel')));
    await t.pumpAndSettle();
    expect(c.planOpen, isTrue, reason: 'cannot cancel in the cloud while offline; kept for resume');
  });

  testWidgets('one click: backup, snapshot, upload, activate with no other prompt', (t) async {
    final c = controller();
    await mount(t, c);
    await t.tap(find.byKey(const ValueKey('first-sync-one-click')));
    await t.pumpAndSettle();
    expect(backups, 1);
    expect(c.active, isTrue, reason: c.message);
    expect(server.migrations.values.single['status'], 'active');
    expect(find.byKey(const ValueKey('first-sync-one-click')), findsNothing);
    expect(c.reconciliation?.ok, isTrue, reason: c.reconciliation?.summary);
    expect(find.byKey(const ValueKey('first-sync-reconciliation')), findsOneWidget);
    expect(find.textContaining('Mutabakat tamam'), findsOneWidget);
  });

  testWidgets('not enrolled: one-time setup card shown, no one-click button; failure is honest', (t) async {
    final c = controller(connected: false);
    var calls = 0;
    t.view.physicalSize = const Size(900, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: FirstSyncPanel(
      controller: c,
      provision: (b, e, p, o) async {
        calls++;
        throw const ProvisioningException('credentials_rejected');
      })))));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('agent-setup')), findsOneWidget);
    expect(find.byKey(const ValueKey('first-sync-one-click')), findsNothing);
    await t.tap(find.byKey(const ValueKey('setup-run')));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Kullanıcı adı veya şifre hatalı.'), findsOneWidget);
  });

  group('Cloud authority binding regression', () {
    const epoch = '12345678-1234-4234-8234-123456789abc';
    const canonicalEpoch = '12345678123442348234123456789abc';

    test('first production freeze binds cloud epoch, not a generated local epoch', () async {
      server.authorityEpoch = epoch;
      final c = controller(requireCloudAuthority: true);
      await c.oneClick();
      expect(c.active, isTrue, reason: c.message);
      expect(c.plan!.authorityEpoch, canonicalEpoch);
      expect(syncStateValue(db, 'authority_epoch'), canonicalEpoch);
      expect(server.migrations.values.single['authority_epoch'], epoch);
    });

    test('never-activated mismatched local epoch is bound only on fresh freeze', () async {
      server.authorityEpoch = epoch;
      final c = controller(requireCloudAuthority: true);
      setSyncState(db, 'authority_epoch', 'a' * 32);
      await c.prepare();
      expect(syncStateValue(db, 'authority_epoch'), 'a' * 32);
      await c.freeze();
      expect(c.planOpen, isTrue, reason: c.message);
      expect(c.plan!.authorityEpoch, canonicalEpoch);
      expect(c.builtAuthorityEpoch, canonicalEpoch);
      expect(server.calls.where((op) => op != 'status'), isEmpty);
    });

    test('previously acknowledged state cannot be silently rebound', () async {
      server.authorityEpoch = epoch;
      final c = controller(requireCloudAuthority: true);
      setSyncState(db, 'authority_epoch', 'a' * 32);
      setSyncState(db, 'last_acked_seq', '5');
      await c.freeze();
      expect(c.planOpen, isFalse);
      expect(syncStateValue(db, 'authority_epoch'), 'a' * 32);
      expect(c.message, contains('Destek'));
      expect(server.calls.where((op) => op != 'status'), isEmpty);
    });

    test('missing authority fails closed in production', () async {
      final c = controller(requireCloudAuthority: true);
      await c.freeze();
      expect(c.planOpen, isFalse);
      expect(c.message, contains('yetki dönemi'));
    });

    test('mismatch discovered after freeze cannot create a remote migration', () async {
      server.authorityEpoch = epoch;
      final c = controller(requireCloudAuthority: true);
      await c.freeze();
      final id = c.plan!.migrationId;
      server.authorityEpoch = 'ffffffff-ffff-ffff-ffff-ffffffffffff';
      await c.start();
      expect(c.plan!.migrationId, id);
      expect(c.planOpen, isTrue);
      expect(c.plan!.lastError, 'authority_mismatch_before_begin');
      expect(server.migrations, isEmpty);
      expect(server.calls, isNot(contains('begin')));
    });
  });

  testWidgets('stuck unbound plan: owner closes it safely, then one click binds the cloud epoch', (t) async {
    const epoch = '12345678-1234-4234-8234-123456789abc';
    final c = controller();
    setSyncState(db, 'authority_epoch', 'a' * 32);
    await c.freeze();
    final old = c.plan!.migrationId;
    server.authorityEpoch = epoch;
    await c.start();
    expect(c.plan!.lastError, 'authority_mismatch_before_begin');
    await mount(t, c);
    expect(find.byKey(const ValueKey('first-sync-recover')), findsOneWidget);
    await shot(t, 'first-sync-5-recover');

    await t.tap(find.byKey(const ValueKey('first-sync-recover')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('first-sync-recover-confirm')));
    await t.pumpAndSettle();
    expect(c.plan!.status, 'aborted');
    expect(c.message, contains('güvenle kapatıldı'));
    expect(find.byKey(const ValueKey('first-sync-recover')), findsNothing);

    await t.tap(find.byKey(const ValueKey('first-sync-one-click')));
    await t.pumpAndSettle();
    expect(c.active, isTrue, reason: c.message);
    expect(c.plan!.migrationId, isNot(old));
    expect(c.plan!.authorityEpoch, epoch.replaceAll('-', ''));
  });

  testWidgets('own plan closed locally but still open in the cloud: freeze explains, recovery unblocks', (t) async {
    const epoch = '12345678-1234-4234-8234-123456789abc';
    final c = controller();
    setSyncState(db, 'authority_epoch', 'a' * 32);
    await c.freeze();
    final old = c.plan!;
    server.authorityEpoch = epoch;
    await server.begin(migrationId: old.migrationId, snapshotRevision: old.snapshotRevision,
        snapshotSeq: old.snapshotSeq, manifestSha256: old.manifestSha256, backupVerified: true);
    db.execute("UPDATE initial_sync_plan SET status='aborted', last_error='epoch_rotated' WHERE migration_id=?",
        [old.migrationId]);
    c.plan = currentInitialSyncPlan(db);
    await c.freeze();
    expect(c.planOpen, isFalse);
    expect(c.recoverable, isTrue);
    expect(c.message, contains('Eski planı güvenle kapat'));
    final before = backups;
    await c.recover();
    expect(backups, before + 1, reason: 'a verified backup is taken first');
    expect(server.migrations[old.migrationId]!['status'], 'safely_aborted');
    expect(c.recoverable, isFalse);
    await c.oneClick();
    expect(c.active, isTrue, reason: c.message);
    expect(c.plan!.authorityEpoch, epoch.replaceAll('-', ''));
  });

  testWidgets('recovery button is hidden for ordinary open plans', (t) async {
    final c = controller();
    await c.freeze();
    await mount(t, c);
    expect(c.planOpen, isTrue);
    expect(find.byKey(const ValueKey('first-sync-recover')), findsNothing);
  });

  group('Dondur never fails silently', () {
    test('freeze without a preview prepares and freezes in one click', () async {
      final c = controller();
      await c.freeze();
      expect(c.planOpen, isTrue);
      expect(c.message, contains('donduruldu'));
    });

    test('a POS change after the preview: one bounded retry on a fresh snapshot', () async {
      final c = controller();
      await c.prepare();
      final s = buildSyntheticState(31);
      store.replace(s, store.read().revision);
      await c.freeze();
      expect(c.planOpen, isTrue);
      expect(c.message, contains('donduruldu'));
    });

    test('a second click never replaces the frozen plan', () async {
      final c = controller();
      await c.freeze();
      final id = c.plan!.migrationId;
      await c.freeze();
      expect(c.plan!.migrationId, id);
      expect(c.message, contains('zaten donduruldu'));
    });

    test('an unexpected error is shown, not swallowed', () async {
      final c = FirstSyncController(db: db, store: store,
          backup: () async => throw StateError('boom'), transport: () async => server);
      await c.freeze();
      await c.start();
      expect(c.message, contains('Beklenmeyen hata'));
      expect(c.message, isNot(contains('boom')), reason: 'no internal data in the message');
      expect(c.busy, isFalse);
    });
  });
}
