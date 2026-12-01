import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/accounts_ui.dart';
import 'package:nohut_falafel_desktop/local_accounts.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  Widget host(LocalAuth auth) => MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: AccountsPanel(auth: auth, employees: const [{'id': 7, 'name': 'Ayşe', 'active': true}]))));

  testWidgets('without an owner only the owner setup is offered', (tester) async {
    final auth = LocalAuth(sqlite3.openInMemory(), iterations: 1000);
    await tester.pumpWidget(host(auth));
    expect(find.byKey(const ValueKey('create-owner')), findsOneWidget);
    expect(find.byKey(const ValueKey('lan-login-required')), findsNothing);
  });

  testWidgets('owner sees users, enables individual login, revokes a device', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final auth = LocalAuth(sqlite3.openInMemory(), iterations: 1000);
    await tester.runAsync(() async {
      await auth.createUser(username: 'sahip', password: 'owner-pass-1', role: 'Yönetici', isOwner: true);
      await auth.createUser(username: 'ayse', password: 'staff-pass-1', role: 'Personel', employeeId: 7);
      await auth.login(username: 'ayse', password: 'staff-pass-1',
          deviceId: 'phone-device-0001-abcdef', client: 'personel', label: 'iPhone');
    });
    await tester.pumpWidget(host(auth));
    expect(find.byKey(const ValueKey('user-ayse')), findsOneWidget);
    expect(find.textContaining('Personel · Ayşe · 1 cihaz'), findsOneWidget);
    auth.setSetting('lan_login_required', '0');
    await tester.pumpWidget(host(auth));
    expect(auth.lanLoginRequired, false);
    await tester.tap(find.byKey(const ValueKey('lan-login-required')));
    await tester.pump();
    expect(auth.lanLoginRequired, true);

    await tester.tap(find.text('Kaldır'));
    await tester.pumpAndSettle();
    expect(auth.devices().single['revoked'], true);
    expect(find.text('Kaldırıldı'), findsOneWidget);
  });

  testWidgets('pending activation is shown and the menu offers a new code', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final auth = LocalAuth(sqlite3.openInMemory(), iterations: 1000);
    await tester.runAsync(() async {
      await auth.createUser(username: 'sahip', password: 'owner-pass-1', role: 'Yönetici', isOwner: true);
      final ayse = await auth.createUser(username: 'ayse', password: 'staff-pass-1', role: 'Personel', employeeId: 7);
      await auth.issueActivation(ayse);
    });
    await tester.pumpWidget(host(auth));
    expect(find.textContaining('aktivasyon bekliyor'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('user-ayse')), matching: find.byTooltip('İşlemler')));
    await tester.pumpAndSettle();
    expect(find.text('Aktivasyon kodu oluştur'), findsOneWidget);
  });

  test('suggested usernames are valid, ascii and unique', () {
    final auth = LocalAuth(sqlite3.openInMemory(), iterations: 1000);
    expect(auth.suggestUsername('Ayşe Yılmaz'), 'ayse');
    expect(auth.suggestUsername('Çağrı'), 'cagri');
    expect(auth.suggestUsername('Ayşe', {'ayse'}), 'ayse2');
    expect(auth.suggestUsername('Al').length, greaterThanOrEqualTo(3));
    expect(auth.suggestUsername('').length, greaterThanOrEqualTo(3));
  });

  testWidgets('accounts are created from existing staff, linked, each with a code', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final auth = LocalAuth(sqlite3.openInMemory(), iterations: 1000);
    await tester.runAsync(() async {
      await auth.createUser(username: 'sahip', password: 'owner-pass-1', role: 'Yönetici', isOwner: true);
    });
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: AccountsPanel(auth: auth, employees: const [
        {'id': 7, 'name': 'Ayşe Yılmaz', 'active': true},
        {'id': 8, 'name': 'Mehmet', 'active': true},
        {'id': 9, 'name': 'Eski Çalışan', 'active': false},
      ])))));
    await tester.tap(find.byKey(const ValueKey('accounts-from-employees')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('from-employee-7')), findsOneWidget);
    expect(find.byKey(const ValueKey('from-employee-9')), findsNothing);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('from-employees-create')));
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('code-ayse')), findsOneWidget);
    expect(find.byKey(const ValueKey('code-mehmet')), findsOneWidget);
    final linked = {for (final u in auth.users()) u['username']: u['employeeId']};
    expect(linked['ayse'], 7);
    expect(linked['mehmet'], 8);
    expect(auth.users().where((u) => u['activation'] != null).length, 2);
    // Codes not used yet: phones keep the old picker until someone activates.
    expect(auth.lanLoginRequired, false);
  });

  test('security events read as Turkish lines with the person named', () {
    expect(auditLine({'at': '2026-11-28T19:37:11Z', 'action': 'user.create', 'target': 'u1'}, {'u1': 'mehmet'}),
        endsWith('Hesap oluşturuldu · mehmet'));
    expect(auditLine({'at': 'not a date', 'action': 'weird.new', 'target': null}, {}),
        'not a date · weird.new');
  });
  testWidgets('link an existing account, exclude linked or inactive staff, revoke old session', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final auth = LocalAuth(db, iterations: 1000);
    late String id, token;
    await tester.runAsync(() async {
      await auth.createUser(username:'sahip',password:'owner-pass-1',role:'Yönetici',isOwner:true);
      await auth.createUser(username:'bagli',password:'staff-pass-2',role:'Personel',employeeId:8);
      id = await auth.createUser(username:'ornek',password:'staff-pass-1',role:'Personel');
      token = (await auth.login(username:'ornek',password:'staff-pass-1',
          deviceId:'phone-device-0001-abcdef',client:'personel')).token;
    });
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: AccountsPanel(auth:auth, employees:const [
        {'id':7,'name':'Ayşe','active':true},
        {'id':8,'name':'Bağlı çalışan','active':true},
        {'id':9,'name':'Pasif çalışan','active':false},
        {'id':10,'name':'Çift kayıt A','active':true},
        {'id':10,'name':'Çift kayıt B','active':true},
      ])))));
    await tester.tap(find.descendant(of:find.byKey(const ValueKey('user-ornek')),matching:find.byTooltip('İşlemler')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Personel ile eşleştir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-link-select')));
    await tester.pumpAndSettle();
    expect(find.text('Pasif çalışan'),findsNothing);
    expect(find.text('Çift kayıt A'),findsNothing);
    expect(find.text('Çift kayıt B'),findsNothing);
    await tester.tap(find.text('Ayşe').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bağla'));
    await tester.pumpAndSettle();
    expect(auth.users().singleWhere((u)=>u['userId']==id)['employeeId'],7);
    expect(auth.check(token,'personel').status,'revoked');
    expect(auth.audit().any((a)=>a['action']=='user.employee_link' && a['target']==id),isTrue);
    await tester.tap(find.descendant(of:find.byKey(const ValueKey('user-ornek')),matching:find.byTooltip('İşlemler')));
    await tester.pumpAndSettle();
    expect(find.text('Personel ile eşleştir'),findsNothing);
  });

  testWidgets('production-default cloud preflight cannot issue an invitation', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final auth = LocalAuth(db, iterations: 1000);
    await tester.runAsync(() async {
      await auth.createUser(username:'sahip',password:'owner-pass-1',role:'Yönetici',isOwner:true);
      await auth.createUser(username:'ayse',password:'staff-pass-1',role:'Personel',employeeId:7);
    });
    await tester.pumpWidget(host(auth));
    await tester.tap(find.descendant(of:find.byKey(const ValueKey('user-ayse')),matching:find.byTooltip('İşlemler')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bulut hesabını eşleştir — ön kontrol'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ön kontrol'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Ön kontrol başarılı'),findsOneWidget);
    expect(find.text('Bulut aktivasyonu henüz kullanıma hazır değil.'),findsOneWidget);
    expect(find.byKey(const ValueKey('cloud-invite-continue')),findsNothing);
  });

}
