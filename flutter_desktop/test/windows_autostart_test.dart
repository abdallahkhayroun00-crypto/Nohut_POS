import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/windows_autostart.dart';

/// A registry of two keys.
class FakeReg {
  final values = <String, String>{};
  bool blocked = false;
  Future<ProcessResult> run(List<String> a) async {
    final id = a[1].contains('StartupApproved') ? 'approved' : 'run';
    switch (a.first) {
      case 'query':
        final v = values[id];
        return ProcessResult(0, v == null ? 1 : 0, v ?? '', '');
      case 'add':
        if (!blocked) values[id] = '    NohutFalafelPOS    REG_SZ    ${a[a.indexOf('/d') + 1]}';
      case 'delete':
        if (!blocked) values.remove(id);
    }
    return ProcessResult(0, blocked ? 1 : 0, '', '');
  }
}

void main() {
  const exe = r'C:\Users\Test\AppData\Local\Programs\Nohut Falafel POS\nohut.exe';
  test('on, off, and switched off in Task Manager', () async {
    final reg = FakeReg();
    final a = WindowsAutostart(run: reg.run, executable: exe);
    expect(await a.enabled(), isFalse);
    expect(await a.set(true), isTrue);
    expect(reg.values['run'], contains('"$exe" --autostart'));
    reg.values['approved'] = '    NohutFalafelPOS    REG_BINARY    030000001122334455667788';
    expect(await a.enabled(), isFalse);
    expect(await a.set(true), isTrue);
    expect(await a.set(false), isFalse);
    expect(reg.values, isEmpty);
  });
  test('an entry of another copy does not count', () async {
    final reg = FakeReg()..values['run'] = r'  NohutFalafelPOS  REG_SZ  "D:\old\nohut.exe" --autostart';
    expect(await WindowsAutostart(run: reg.run, executable: exe).enabled(), isFalse);
  });
  testWidgets('the switch shows what Windows has', (t) async {
    final reg = FakeReg();
    await t.pumpWidget(MaterialApp(theme: NohutBrand.theme(), home: Scaffold(body:
      WindowsAutostartSetting(autostart: WindowsAutostart(run: reg.run, executable: exe)))));
    await t.pumpAndSettle();
    final key = find.byKey(const ValueKey('windows-autostart'));
    await t.tap(key);
    await t.pumpAndSettle();
    expect(t.widget<Switch>(key).value, isTrue);
    reg.blocked = true;
    await t.tap(key);
    await t.pumpAndSettle();
    expect(t.widget<Switch>(key).value, isTrue);
    expect(find.textContaining('izin vermedi'), findsOneWidget);
  });
}
