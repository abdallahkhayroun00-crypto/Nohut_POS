// Windows Kullanıcılar & Güvenlik: owner + staff list, 2FA setup, accounts from
// Personel and their one-time codes. PNGs only when NOHUT_RENDER_DIR is set.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/accounts_ui.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/local_accounts.dart';
import 'package:sqlite3/sqlite3.dart';

import 'pos_flow_render_test.dart' show shot;

void main() {
  testWidgets('accounts panel, 2FA and accounts from Personel', (t) async {
    await t.runAsync(() async {
      final body = FontLoader(NohutBrand.bodyFont)
        ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
        ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
      final heading = FontLoader(NohutBrand.headingFont)
        ..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await Future.wait([body.load(), heading.load(), icons.load()]);
    });
    t.view.physicalSize = const Size(1280, 1500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final auth = LocalAuth(sqlite3.openInMemory(), iterations: 1000);
    await t.runAsync(() async {
      await auth.createUser(username: 'sahip', password: 'owner-pass-1', role: 'Yönetici', isOwner: true);
      await auth.createUser(username: 'ayse', password: 'staff-pass-1', role: 'Personel', employeeId: 7);
    });
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: NohutBrand.bodyFont, scaffoldBackgroundColor: const Color(0xFFF6F4EC)),
      home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(24),
        child: AccountsPanel(auth: auth, employees: const [
          {'id': 7, 'name': 'Ayşe Yılmaz', 'active': true},
          {'id': 8, 'name': 'Mehmet Demir', 'active': true},
          {'id': 9, 'name': 'Zeynep Kaya', 'active': true},
        ])))));
    await t.pumpAndSettle();
    await shot(t, 'accounts-1-list');

    await t.tap(find.descendant(of: find.byKey(const ValueKey('user-sahip')), matching: find.byTooltip('İşlemler')));
    await t.pumpAndSettle();
    await t.tap(find.text('İki adımlı doğrulamayı kur'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await shot(t, 'accounts-2-mfa');
    await t.tap(find.text('Vazgeç'));
    await t.pumpAndSettle();

    await t.ensureVisible(find.byKey(const ValueKey('accounts-from-employees')));
    await t.tap(find.byKey(const ValueKey('accounts-from-employees')));
    await t.pumpAndSettle();
    await shot(t, 'accounts-3-from-personel');
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('from-employees-create')));
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await shot(t, 'accounts-4-codes');
  });
}
