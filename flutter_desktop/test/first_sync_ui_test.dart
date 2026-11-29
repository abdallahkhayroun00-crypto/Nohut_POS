// Windows-only first-sync panel (synthetic data). No login, no approval.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_finance_serializer.dart';
import 'package:nohut_falafel_desktop/first_sync.dart';
import 'package:nohut_falafel_desktop/first_sync_ui.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/sync_outbox.dart';

import 'support/fake_first_sync_cloud.dart';

void main() {
  late Directory dir;
  late PosStore store;
  late FakeCloud cloud;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nohut-fs-ui');
    store = PosStore(databaseFile: '${dir.path}/db.sqlite3');
    cloud = FakeCloud();
    final s = store.read().data;
    s['employees'] = [
      {'id': 1, 'name': 'Sentetik', 'role': 'Yönetici', 'active': true},
    ];
    expect(store.replace(s, store.read().revision).ok, true);
  });
  tearDown(() {
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t, FirstSyncRunner? runner) => t.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: FirstSyncPanel(store: store, runner: runner))),
      ));

  void addBackup({String status = 'ok', String? sha}) => store.recordBackupHistory(
        backupId: 'b-${DateTime.now().microsecondsSinceEpoch}',
        createdAt: '2026-11-29T09:00:00.000Z',
        revision: store.read().revision,
        fileSizeBytes: 1000,
        compressedBytes: 500,
        sha256: sha ?? 'a1b2c3d4${'0' * 56}',
        destination: 'local',
        status: status,
        verifiedAt: '2026-11-29T09:00:01.000Z',
      );

  FirstSyncRunner runner() => FirstSyncRunner(store, cloud, CloudIdentityMap(store.authDatabase), batchEvents: 2, activationChunk: 1);

  testWidgets('without a provisioned cloud agent it says so and cannot start', (t) async {
    await pump(t, null);
    expect(find.byKey(const ValueKey('first-sync-not-configured')), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('first-sync-start'))).onPressed, isNull);
  });

  testWidgets('without a verified backup the button stays disabled and explains why', (t) async {
    await pump(t, runner());
    expect(find.textContaining('Doğrulanmış yedek yok'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('first-sync-start'))).onPressed, isNull);
    addBackup(status: 'failed'); // a failed backup does not count
    await pump(t, runner());
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('first-sync-start'))).onPressed, isNull);
  });

  testWidgets('one tap runs everything: upload, verify, activate; shows the backup fingerprint', (t) async {
    addBackup();
    await pump(t, runner());
    expect(find.textContaining('A1B2C3D4'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('first-sync-start')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await t.pump();
    expect(find.textContaining('Tamamlandı'), findsOneWidget);
    expect(cloud.status, 'active');
    expect(outboxEnabled(store.authDatabase), true);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('first-sync-start'))).onPressed, isNull, reason: 'cannot start twice');
  });

  testWidgets('a network error is shown in Turkish and the next tap resumes', (t) async {
    addBackup();
    cloud.failStageAfter = 0; // the very first upload call fails (this state has a single batch)
    final r = runner();
    await pump(t, r);
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('first-sync-start')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await t.pump();
    expect(find.byKey(const ValueKey('first-sync-error')), findsOneWidget);
    expect(find.textContaining('İnternet bağlantısı kesildi'), findsOneWidget);
    expect(find.text('Devam Et'), findsOneWidget);
    cloud.failStageAfter = -1;
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('first-sync-start')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await t.pump();
    expect(find.textContaining('Tamamlandı'), findsOneWidget);
  });

  testWidgets('abort before completion clears the local attempt', (t) async {
    addBackup();
    cloud.failStageAfter = 0;
    final r = runner();
    await pump(t, r);
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('first-sync-start')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await t.pump();
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('first-sync-abort')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await t.pump();
    expect(find.textContaining('İptal edildi'), findsOneWidget);
    expect(cloud.status, 'safely_aborted');
  });

  test('latestVerifiedBackup picks the newest good backup only', () {
    expect(latestVerifiedBackup(store), isNull);
    addBackup(status: 'failed', sha: 'f' * 64);
    expect(latestVerifiedBackup(store), isNull);
    addBackup(sha: 'c' * 64);
    expect(latestVerifiedBackup(store)!.sha256, 'c' * 64);
  });
}
