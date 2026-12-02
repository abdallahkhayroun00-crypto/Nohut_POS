import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/main.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/windows_pin_lock.dart';
import 'package:nohut_falafel_desktop/local_accounts.dart';
import 'package:nohut_falafel_desktop/primary_windows_remembered_auth.dart';
import 'package:nohut_falafel_desktop/remote_windows_auth.dart';
import 'package:nohut_falafel_desktop/windows_vault.dart';
import 'package:sqlite3/sqlite3.dart';

class MemoryVault implements SecretRecordVault {
  Map<String,dynamic>? record;
  @override
  bool get exists => record != null;
  @override
  Map<String,dynamic>? read() => record;
  @override
  void write(Map<String,dynamic> fields) => throw UnsupportedError('read only');
  @override
  String? setAside(String suffix) => throw UnsupportedError('read only');
}

void main() {
  late Database db;
  late LocalAuth auth;
  late MemoryVault vault;
  late DateTime now;
  const device = 'synthetic-windows-device';
  const username = 'synthetic-owner';
  const password = 'synthetic-password-1';
  const pin = '58291';
  const denied = RemoteLoginStatus.refused;

  setUp(() async {
    db = sqlite3.openInMemory();
    now = DateTime.utc(2026,12,2);
    auth = LocalAuth(db,clock:()=>now,iterations:1000);
    final owner = await auth.createUser(username:username,password:password,role:'Yönetici',isOwner:true);
    final login = await auth.login(username:username,password:password,client:'windows',deviceId:device);
    await auth.setPin(login.token,'windows',pin);
    vault = MemoryVault()..record = {'version':1,'token':login.token,'userId':owner,'deviceId':device,'username':username};
  });
  tearDown(()=>db.close());

  test('existing owner session can unlock offline after idle lock, with five digit PIN only',() async {
    final gate = PrimaryWindowsRememberedAuth(auth,vault);
    now = now.add(const Duration(hours:1));
    expect(await gate.rememberedUsername(),username);
    expect((await gate.resumeWithPin('1234')).status,denied);
    expect((await gate.resumeWithPin('47302')).status,denied);
    expect((await gate.login('other-user',pin)).status,denied);
    expect((await gate.resumeWithPin(pin)).status,RemoteLoginStatus.authenticated);
  });

  test('reject missing, mismatched, expired and revoked records',() async {
    final gate = PrimaryWindowsRememberedAuth(auth,vault);
    final saved = Map<String,dynamic>.of(vault.record!);
    vault.record = null;
    expect(await gate.rememberedUsername(),isNull);
    expect((await gate.resumeWithPin(pin)).status,denied);
    for (final key in ['userId','deviceId','username','token']) {
      vault.record = {...saved,key:'incorrect-binding'};
      await expectLater(gate.rememberedUsername(),throwsFormatException);
      expect((await gate.resumeWithPin(pin)).status,denied);
    }
    vault.record = saved;
    now = now.add(const Duration(days:31));
    expect((await gate.resumeWithPin(pin)).status,denied);
    now = now.subtract(const Duration(days:31));
    auth.revokeDevice(device);
    expect((await gate.resumeWithPin(pin)).status,denied);
  });

  test('refuse valid staff and non-Windows owner sessions',() async {
    final gate = PrimaryWindowsRememberedAuth(auth,vault);
    final staff = await auth.createUser(username:'synthetic-staff',password:password,role:'Personel',employeeId:2);
    const staffDevice = 'synthetic-staff-device';
    final l = await auth.login(username:'synthetic-staff',password:password,deviceId:staffDevice,client:'windows');
    await auth.setPin(l.token,'windows',pin);
    vault.record = {'version':1,'token':l.token,'userId':staff,'deviceId':staffDevice,'username':'synthetic-staff'};
    expect((await gate.resumeWithPin(pin)).status,denied);
    const phone = 'synthetic-owner-phone';
    final p = await auth.login(username:username,password:password,deviceId:phone,client:'yonetici');
    await auth.setPin(p.token,'yonetici',pin);
    vault.record = {'version':1,'token':p.token,'userId':p.context.userId,'deviceId':phone,'username':username};
    expect((await gate.resumeWithPin(pin)).status,denied);
  });

  test('open owner session revalidation refuses replacement and revocation',() async {
    final gate = PrimaryWindowsRememberedAuth(auth,vault);
    expect(gate.sessionStillAuthorized(),isFalse);
    expect((await gate.resumeWithPin(pin)).status,RemoteLoginStatus.authenticated);
    expect(gate.sessionStillAuthorized(),isTrue);
    final saved = Map<String,dynamic>.of(vault.record!);
    vault.record = {...saved,'token':'different-session'};
    expect(gate.sessionStillAuthorized(),isFalse);
    vault.record = saved;
    expect(gate.sessionStillAuthorized(),isFalse,reason:'restoring record must not reopen POS');
    expect((await gate.resumeWithPin(pin)).status,RemoteLoginStatus.authenticated);
    auth.revokeDevice(device);
    expect(gate.sessionStillAuthorized(),isFalse);
  });

  test('local PIN rotation invalidates open UI and old PIN',() async {
    final gate=PrimaryWindowsRememberedAuth(auth,vault);
    expect((await gate.resumeWithPin(pin)).status,RemoteLoginStatus.authenticated);
    expect(gate.sessionStillAuthorized(),isTrue);
    await auth.setPin(vault.record!['token'] as String,'windows','47302');
    expect(gate.sessionStillAuthorized(),isFalse);
    expect((await gate.resumeWithPin(pin)).status,denied);
    expect((await gate.resumeWithPin('47302')).status,RemoteLoginStatus.authenticated);
    expect(gate.sessionStillAuthorized(),isTrue);
  });

  test('persistent attempt limit cannot be bypassed by rebuilding gate',() async {
    for(var i=0;i<5;i++) {
      final gate=PrimaryWindowsRememberedAuth(auth,vault);
      expect((await gate.resumeWithPin('47302')).status,denied);
    }
    expect((await PrimaryWindowsRememberedAuth(auth,vault).resumeWithPin(pin)).status,denied);
  });

  testWidgets('original ManagerDesktop review path uses existing account PIN instead of old local lock', (tester) async {
    final folder=Directory.systemTemp.createTempSync('nohut-primary-auth-');
    final file='${folder.path}/pos.sqlite3';
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      folder.deleteSync(recursive:true);
    });
    final fixture=MemoryVault();
    await tester.runAsync(() async {
      final store=PosStore(databaseFile:file);
      try {
        final local=LocalAuth(store.authDatabase,iterations:1000);
        final owner=await local.createUser(username:username,password:password,role:'Yönetici',isOwner:true);
        final l=await local.login(username:username,password:password,client:'windows',deviceId:device);
        await local.setPin(l.token,'windows',pin);
        await WindowsPinLock(local,iterations:1000).setInitial('1676');
        fixture.record={'version':1,'token':l.token,'userId':owner,'deviceId':device,'username':username};
      } finally { store.dispose(); }
    });
    tester.view.physicalSize=const Size(1600,900);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(NohutFalafelApp(databaseFile:file,startServer:false,requirePin:true,primaryOwnerVault:fixture));
    await tester.pumpAndSettle();
    expect(find.byType(ManagerDesktop),findsOneWidget);
    expect(find.byType(WindowsPinGate),findsNothing);
    expect(find.text('Genel Bakış'),findsNothing);
    expect(find.text(username),findsOneWidget);
    final input=find.byKey(const ValueKey('remote-pin'));
    final button=find.byKey(const ValueKey('remote-submit'));
    await tester.enterText(input,'1676');
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Genel Bakış'),findsNothing);
    await tester.enterText(input,pin);
    await tester.runAsync(() async { await tester.tap(button); await Future<void>.delayed(const Duration(milliseconds:100)); });
    await tester.pumpAndSettle();
    expect(find.text('Genel Bakış'),findsWidgets);
    expect(find.byType(WindowsPinGate),findsNothing);
    expect(find.text('Uzak Bilgisayar'),findsNothing);
    fixture.record=null;
    await tester.pump(const Duration(seconds:6));
    await tester.pumpAndSettle();
    expect(find.text('Genel Bakış'),findsNothing);
    expect(find.text('Oturum artık geçerli değil. Yeniden giriş yapın.'),findsOneWidget);
    expect(find.byType(WindowsPinGate),findsNothing);
    expect(tester.takeException(),isNull);
  });

}
