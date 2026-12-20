// Owner 2026-12-20: a Yönetici on a new device is approved on the POS only;
// after Onayla the POS shows the one-time code for the phone.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_device_approval.dart';

void main() {
  testWidgets('device request: no role/employee pickers; Onayla returns a plain approval', (t) async {
    final request = DeviceLinkRequest.fromJson({
      'requestId': 'r9', 'username': 'omer1', 'role': 'Yönetici', 'label': 'Android', 'kind': 'pin_reset',
    })!;
    expect(request.isDevice, true);
    DeviceLinkDecision? got;
    await t.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(body: Center(child: FilledButton(
      onPressed: () async => got = await showDialog<DeviceLinkDecision>(context: context,
          builder: (_) => DeviceApprovalDialog(request: request, employees: const {1: 'Ömer'})),
      child: const Text('aç')))))));
    await t.tap(find.text('aç'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('device-approval-role')), findsNothing);
    expect(find.byKey(const ValueKey('device-approval-employee')), findsNothing);
    expect(find.byKey(const ValueKey('device-approval-code-note')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('device-approval-approve')));
    await t.pumpAndSettle();
    expect(got?.approve, true);
    expect(got?.role, null);
    expect(got?.employeeId, null);
  });

  testWidgets('code dialog shows the six digits', (t) async {
    await t.pumpWidget(const MaterialApp(home: DeviceCodeDialog(username: 'omer1', code: '204913')));
    expect(find.text('204 913'), findsOneWidget);
    expect(find.text('omer1 onaylandı'), findsOneWidget);
  });

  test('unknown kinds stay new-account requests', () {
    final r = DeviceLinkRequest.fromJson({'requestId': 'a', 'username': 'selma', 'role': 'Personel', 'kind': 'x'})!;
    expect(r.isDevice, false);
  });
}
