import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/main.dart' as cashier;
import 'package:nohut_falafel_desktop/remote_windows_app.dart';

void main() {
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
