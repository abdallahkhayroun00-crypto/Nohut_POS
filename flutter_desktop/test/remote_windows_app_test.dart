import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/main.dart' as cashier;
import 'package:nohut_falafel_desktop/remote_windows_app.dart';
import 'package:nohut_falafel_desktop/remote_windows_auth.dart';

class FakeRemoteAuth implements RemoteWindowsAuth {
  RemoteLoginResult next = const RemoteLoginResult(RemoteLoginStatus.refused);
  int logins = 0, ownerChecks = 0, approvals = 0, cancels = 0;
  @override
  Future<RemoteLoginResult> login(String identifier, String pin) async {
    logins++;
    return next;
  }
  @override
  Future<RemoteLoginResult> verifyOwner(String password, String totp, {String? email}) async {
    ownerChecks++;
    return next;
  }
  @override
  Future<RemoteLoginResult> checkDeviceApproval() async {
    approvals++;
    return next;
  }
  @override
  Future<void> cancel() async { cancels++; }
}

class FakeRememberedAuth extends FakeRemoteAuth implements RememberedWindowsAuth {
  String? username = 'synthetic-owner';
  int resumes = 0;
  @override
  Future<String?> rememberedUsername() async => username;
  @override
  Future<RemoteLoginResult> resumeWithPin(String pin) async {
    resumes++;
    return next;
  }
  @override
  Future<void> cancel() async {
    await super.cancel();
    username = null;
  }
}

class FakeDeviceConfirmationAuth extends FakeRemoteAuth implements WindowsDeviceConfirmation {
  int confirmations = 0;
  @override
  Future<RemoteLoginResult> confirmNewDevice(String code) async {
    confirmations++;
    return next;
  }
}

class FakeRecoveryAuth extends FakeRemoteAuth implements RemotePinRecovery {
  int recoveries = 0;
  @override
  Future<RemoteLoginResult> recoverPin(String identifier, String newPin,
      String password, String totp, {String? email}) async {
    recoveries++;
    return next;
  }
}

Future<void> enterLogin(WidgetTester tester) async {
  await tester.enterText(find.byKey(const ValueKey('remote-identifier')), 'synthetic@example.invalid');
  await tester.enterText(find.byKey(const ValueKey('remote-pin')), '12345');
  await tester.tap(find.byKey(const ValueKey('remote-submit')));
  await tester.pumpAndSettle();
}

void main() {
  test('only exact five-digit PIN and six-digit TOTP are accepted', () {
    expect(validRemotePin('12345'), isTrue);
    expect(validRemotePin('123456'), isFalse);
    expect(validRemotePin('1234a'), isFalse);
    expect(validRemoteTotp('123456'), isTrue);
    expect(validRemoteTotp('12345'), isFalse);
    expect(validRemoteIdentifier('omer1'), isTrue);
    expect(validRemoteIdentifier(''), isFalse);
  });

  testWidgets('trusted-device login only opens dashboard after verified success', (tester) async {
    final auth = FakeRemoteAuth();
    await tester.pumpWidget(RemoteWindowsApp(auth: auth,
      authenticatedBuilder: (_) => const Text('Synthetic dashboard')));
    await enterLogin(tester);
    expect(find.text('Synthetic dashboard'), findsNothing);
    expect(find.text('Giriş doğrulanamadı.'), findsOneWidget);
    auth.next = const RemoteLoginResult(RemoteLoginStatus.authenticated);
    await enterLogin(tester);
    expect(find.text('Synthetic dashboard'), findsOneWidget);
    await tester.tap(find.text('Çıkış Yap'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic dashboard'), findsNothing);
    expect(auth.cancels, 1);
  });

  testWidgets('remembered account displays PIN only and requires server success', (tester) async {
    final auth = FakeRememberedAuth();
    await tester.pumpWidget(RemoteWindowsApp(auth: auth,
      authenticatedBuilder: (_) => const Text('Synthetic dashboard')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('remote-identifier')), findsNothing);
    expect(find.text('synthetic-owner'), findsOneWidget);
    Future<void> submit() async {
      await tester.enterText(find.byKey(const ValueKey('remote-pin')), '58291');
      await tester.tap(find.byKey(const ValueKey('remote-submit')));
      await tester.pumpAndSettle();
    }
    await submit();
    expect(auth.resumes, 1);
    expect(auth.logins, 0);
    expect(find.text('Synthetic dashboard'), findsNothing);
    auth.next = const RemoteLoginResult(RemoteLoginStatus.authenticated);
    await submit();
    expect(auth.resumes, 2);
    expect(find.text('Synthetic dashboard'), findsOneWidget);
    await tester.tap(find.text('Çıkış Yap'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('remote-identifier')), findsOneWidget);
  });

  testWidgets('shared account gate preserves original POS presentation and builds it only on success', (tester) async {
    final auth = FakeRememberedAuth();
    var builds = 0;
    await tester.pumpWidget(MaterialApp(home: WindowsAccountGate(
      auth: auth, remotePresentation: false,
      authenticatedBuilder: (_) {
        builds++;
        return const Scaffold(body: Text('Original POS fixture'));
      },
    )));
    await tester.pumpAndSettle();
    expect(find.text('Nohut POS'), findsOneWidget);
    expect(find.text('Uzak Bilgisayar'), findsNothing);
    expect(find.byKey(const ValueKey('remote-identifier')), findsNothing);
    expect(builds, 0);
    Future<void> submit(String pin) async {
      await tester.enterText(find.byKey(const ValueKey('remote-pin')), pin);
      await tester.tap(find.byKey(const ValueKey('remote-submit')));
      await tester.pumpAndSettle();
    }
    await submit('1234');
    expect(auth.resumes, 0);
    expect(builds, 0);
    await submit('58291');
    expect(auth.resumes, 1);
    expect(builds, 0);
    auth.next = const RemoteLoginResult(RemoteLoginStatus.authenticated);
    await submit('58291');
    expect(find.text('Original POS fixture'), findsOneWidget);
    expect(find.text('Uzak Bilgisayar'), findsNothing);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byKey(const ValueKey('pin-entry')), findsNothing);
    expect(builds, greaterThan(0));
  });

  testWidgets('new owner device requires password and TOTP before dashboard', (tester) async {
    final auth = FakeRemoteAuth()..next = const RemoteLoginResult(
      RemoteLoginStatus.verificationRequired, verification: RemoteVerificationKind.ownerTotp);
    await tester.pumpWidget(RemoteWindowsApp(auth: auth,
      authenticatedBuilder: (_) => const Text('Synthetic dashboard')));
    await enterLogin(tester);
    expect(find.text('Synthetic dashboard'), findsNothing);
    expect(find.byKey(const ValueKey('remote-pin')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('remote-password')), 'synthetic-password');
    await tester.enterText(find.byKey(const ValueKey('remote-totp')), '123456');
    auth.next = const RemoteLoginResult(RemoteLoginStatus.authenticated);
    await tester.tap(find.byKey(const ValueKey('remote-submit')));
    await tester.pumpAndSettle();
    expect(auth.ownerChecks, 1);
    expect(find.text('Synthetic dashboard'), findsOneWidget);
  });

  testWidgets('device approval never opens dashboard before server approval', (tester) async {
    final auth = FakeRemoteAuth()..next = const RemoteLoginResult(
      RemoteLoginStatus.verificationRequired, verification: RemoteVerificationKind.deviceApproval);
    await tester.pumpWidget(RemoteWindowsApp(auth: auth,
      authenticatedBuilder: (_) => const Text('Synthetic dashboard')));
    await enterLogin(tester);
    expect(find.text('Synthetic dashboard'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('remote-submit')));
    await tester.pumpAndSettle();
    expect(auth.approvals, 1);
    expect(find.text('Synthetic dashboard'), findsNothing);
    auth.next = const RemoteLoginResult(RemoteLoginStatus.authenticated);
    await tester.tap(find.byKey(const ValueKey('remote-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic dashboard'), findsOneWidget);
  });

  testWidgets('new device confirmation is masked and requires adapter success', (tester) async {
    final auth = FakeDeviceConfirmationAuth()..next = const RemoteLoginResult(
      RemoteLoginStatus.verificationRequired, verification: RemoteVerificationKind.deviceConfirmation);
    await tester.pumpWidget(MaterialApp(home: WindowsAccountGate(auth: auth,
      remotePresentation: false, authenticatedBuilder: (_) => const Text('Original POS fixture'))));
    await enterLogin(tester);
    final field = find.byKey(const ValueKey('device-confirmation-code'));
    final submit = find.byKey(const ValueKey('remote-submit'));
    expect(tester.widget<TextField>(field).obscureText,isTrue);
    expect(find.byKey(const ValueKey('remote-totp')),findsNothing);
    expect(find.text('Original POS fixture'),findsNothing);
    await tester.enterText(field,'321');
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(auth.confirmations,0);
    auth.next = const RemoteLoginResult(RemoteLoginStatus.refused);
    await tester.enterText(field,'3210');
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(auth.confirmations,1);
    expect(find.text('Original POS fixture'),findsNothing);
    expect(tester.widget<TextField>(field).controller!.text,isEmpty);
    auth.next = const RemoteLoginResult(RemoteLoginStatus.authenticated);
    await tester.enterText(field,'4321');
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(auth.confirmations,2);
    expect(find.text('Original POS fixture'),findsOneWidget);
  });

  testWidgets('recovery explains weak and mismatched PIN before invoking auth', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final auth = FakeRecoveryAuth();
    await tester.pumpWidget(RemoteWindowsApp(auth: auth,
      authenticatedBuilder: (_) => const Text('Synthetic dashboard')));
    await tester.tap(find.byKey(const ValueKey('recovery-open')));
    await tester.pumpAndSettle();
    Future<void> fill(String field, String value) async {
      final finder = find.byKey(ValueKey(field));
      await tester.ensureVisible(finder);
      await tester.enterText(finder, value);
    }
    Future<void> submit() async {
      final finder = find.byKey(const ValueKey('recovery-submit'));
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    await fill('recovery-identifier', 'synthetic@example.invalid');
    await tester.pumpAndSettle();
    await fill('recovery-password', 'synthetic-password');
    await fill('recovery-totp', '123456');
    await fill('recovery-pin', '12345');
    await fill('recovery-repeat', '12345');
    await submit();
    expect(find.text('Yeni PIN çok kolay. Ardışık, tekrarlı veya yaygın PIN kullanmayın.'), findsOneWidget);
    expect(auth.recoveries, 0);
    await fill('recovery-pin', '58291');
    await submit();
    expect(find.text('Yeni PIN ve PIN tekrarı eşleşmiyor.'), findsOneWidget);
    expect(auth.recoveries, 0);
    await fill('recovery-repeat', '58291');
    auth.next = const RemoteLoginResult(RemoteLoginStatus.authenticated);
    await submit();
    expect(auth.recoveries, 1);
    expect(find.text('Synthetic dashboard'), findsOneWidget);
  });

  test('legacy startup is unchanged; remote flags select isolated entry', () {
    expect(isRemoteWindowsLaunch([]), isFalse);
    expect(isRemoteWindowsLaunch(['--remote']), isTrue);
    expect(isRemoteWindowsLaunch(['--remote=unknown']), isTrue);
  });

  testWidgets('remote entry never mounts the authoritative cashier', (tester) async {
    cashier.main(['--remote']);
    await tester.pumpAndSettle();
    expect(find.byType(RemoteWindowsApp), findsOneWidget);
    expect(find.byType(cashier.ManagerDesktop), findsNothing);
    expect(find.byKey(const ValueKey('remote-unavailable')), findsOneWidget);
    expect(find.byType(TextField), findsNothing,
        reason: 'no credentials solicited before real auth integration');
  });
}
