import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/backup_container.dart';
import 'package:nohut_falafel_desktop/backup_service.dart';
import 'package:nohut_falafel_desktop/backup_ui.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

class _UnreadableKeys extends MemoryRecoveryKeyStore {
  @override
  String? get loadError => 'Windows güvenli kasa anahtar dosyasını açamadı (X).';
}

void main() {
  test('an unreadable credential file is set aside, never deleted', () async {
    final dir = Directory.systemTemp.createTempSync('nohut-aside');
    try {
      final f = File('${dir.path}/backup-recovery-key.dpapi')..writeAsStringSync('opaque');
      final moved = await setAsideUnreadable(f, now: DateTime.utc(2026, 11, 29, 17, 30));
      expect(moved!.existsSync(), isTrue);
      expect(moved.readAsStringSync(), 'opaque');
      expect(f.existsSync(), isFalse);
      expect(moved.path, contains('.unreadable-'));
      expect(await setAsideUnreadable(f), isNull);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('unreadable key file: explicit warning, old backups mentioned', (t) async {
    final dir = Directory.systemTemp.createTempSync('nohut-bkui2');
    final store = PosStore(databaseFile: '${dir.path}/nohut-pos.sqlite3');
    final service = BackupService(store, keyStore: _UnreadableKeys());
    try {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
          child: BackupPanel(service: service, restore: RestoreManager(store.filePath))))));
      await t.runAsync(() async => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      expect(find.textContaining('güvenli kasa'), findsOneWidget);
      expect(find.textContaining('eski anahtarla'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('backup-run-now')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('backup-message')), findsOneWidget);
      expect(t.takeException(), isNull);
    } finally {
      service.dispose();
      store.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('Yedekleme: no key → disabled; key → Şimdi Yedekle works',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('nohut-bkui');
    final store = PosStore(databaseFile: '${dir.path}/nohut-pos.sqlite3');
    final keys = MemoryRecoveryKeyStore();
    final service = BackupService(store, keyStore: keys,
        container: BackupContainer(
            kdf: const BackupKdf(memoryKiB: 19456, iterations: 1),
            random: Random(1)));
    final restore = RestoreManager(store.filePath);
    Future<void> mount() => t.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(
            child: BackupPanel(
                key: UniqueKey(), service: service, restore: restore)))));
    try {
      await mount();
      await t.pumpAndSettle();
      expect(find.text('Kurtarma Anahtarı Oluştur'), findsOneWidget);
      final button = t.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Şimdi Yedekle'));
      expect(button.onPressed, isNotNull, reason: 'never a silently dead button');
      expect(find.byKey(const ValueKey('backup-key-notice')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('backup-run-now')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('backup-message')), findsOneWidget);
      expect(find.textContaining('kurtarma anahtarı'), findsWidgets);

      await t.runAsync(() => keys.save(RecoveryKey.generate(Random(2))));
      await mount();
      await t.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await t.pumpAndSettle();
      expect(find.text('Kurtarma Anahtarı Oluştur'), findsNothing);
      final result = await t.runAsync(() => service.runNow());
      expect(result!.ok, true, reason: result.message);
      await mount();
      await t.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await t.pumpAndSettle();
      expect(find.text('Doğrula'), findsOneWidget);
      expect(find.text('Geri Yükle'), findsOneWidget);
      expect(t.takeException(), isNull);
    } finally {
      service.dispose();
      store.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
