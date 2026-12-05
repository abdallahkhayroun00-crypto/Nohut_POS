import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/desktop_authority.dart';
import 'package:nohut_falafel_desktop/main.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('role comes from --secondary only; default is primary', () {
    expect(DesktopAuthority.fromArguments(const []), DesktopAuthority.primary);
    expect(DesktopAuthority.fromArguments(const ['--remote']), DesktopAuthority.primary);
    expect(DesktopAuthority.fromArguments(const ['--secondary']), DesktopAuthority.secondary);
    expect(DesktopAuthority.secondary.runsAuthorityServices, isFalse);
  });

  test('mirror store is in memory, sealed at engine level, loadable only via loadMirror', () {
    final store = PosStore.mirror();
    addTearDown(store.dispose);
    expect(store.filePath, ':memory:');
    store.sealMirror();
    final head = store.read();
    expect(() => store.replace(<String, dynamic>{...head.data}, head.revision), throwsA(isA<SqliteException>()));
    expect(() => store.authDatabase.execute('CREATE TABLE x(a)'), throwsA(isA<SqliteException>()));
    final next = <String, dynamic>{...head.data, 'settings': {'marker': 1}};
    store.loadMirror(next);
    expect((store.read().data['settings'] as Map)['marker'], 1);
    expect(() => store.replace(<String, dynamic>{...store.read().data}, store.read().revision), throwsA(isA<SqliteException>()));
  });

  test('a normal store cannot be sealed or mirror-loaded', () {
    final dir = Directory.systemTemp.createTempSync('nohut-primary');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = PosStore(databaseFile: p.join(dir.path, 'a.sqlite3'));
    addTearDown(store.dispose);
    expect(store.isMirror, isFalse);
    expect(store.sealMirror, throwsStateError);
    expect(() => store.loadMirror({}), throwsStateError);
  });

  testWidgets('secondary shell starts no authority service and creates no database file', (tester) async {
    final dir = Directory.systemTemp.createTempSync('nohut-secondary');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = p.join(dir.path, 'must-not-exist.sqlite3');
    await tester.pumpWidget(NohutFalafelApp(
      databaseFile: file, authority: DesktopAuthority.secondary));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(MaterialApp), findsOneWidget);
    expect(dir.listSync(), isEmpty, reason: 'no database, WAL, restore or backup files');
    await tester.pumpWidget(const SizedBox());
  });
}
