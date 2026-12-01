import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_account_link_plan.dart';
import 'package:nohut_falafel_desktop/staff_cloud_invite_dialog.dart';

CloudAccountLinkPlan plan() {
  final user = <String,dynamic>{'userId':'synthetic-local','username':'sample_staff',
    'employeeId':12,'role':'Personel','active':true,'isOwner':false,
    'grants':['tables.view']};
  return CloudAccountLinkPlan.prepare(user:user,users:[user],
    employees:[{'id':12,'active':true}]);
}

void main() {
  Future<void> open(WidgetTester tester, StaffCloudInviteIssuer issuer) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) =>
      TextButton(onPressed: () => showStaffCloudInviteDialog(context, plan:plan(),
        revalidate:plan,issue:issuer), child:const Text('Open'))))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester) async {
    await tester.enterText(find.byKey(const ValueKey('cloud-owner-email')),'owner@example.invalid');
    await tester.enterText(find.byKey(const ValueKey('cloud-owner-password')),'synthetic-password');
    await tester.enterText(find.byKey(const ValueKey('cloud-owner-totp')),'123456');
    await tester.ensureVisible(find.byKey(const ValueKey('cloud-invite-confirm')));
    await tester.tap(find.byKey(const ValueKey('cloud-invite-confirm')));
    await tester.pump();
  }

  testWidgets('explicit confirmation, one dispatch, one-time receipt and close', (tester) async {
    tester.view.physicalSize=const Size(1200,1000);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.reset);
    final pending=Completer<({String code,DateTime expiresAt})>();
    var calls=0;
    await open(tester, ({required plan,required revalidate,required email,required password,required totpCode}) async {
      calls++;
      expect(plan.employeeId,12);
      expect(revalidate().grants,['tables.view']);
      expect(email,'owner@example.invalid');
      expect(password,'synthetic-password');
      expect(totpCode,'123456');
      return pending.future;
    });
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('cloud-invite-submit'))).onPressed,isNull);
    await fill(tester);
    await tester.tap(find.byKey(const ValueKey('cloud-invite-submit')));
    await tester.pump();
    expect(calls,1);
    expect(find.byKey(const ValueKey('cloud-owner-password')),findsNothing);
    expect(find.byKey(const ValueKey('cloud-invite-submit')),findsNothing);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton,'Kapat')).onPressed,isNull);
    pending.complete((code:'A2B3C4',expiresAt:DateTime.now().toUtc().add(const Duration(hours:72))));
    await tester.pumpAndSettle();
    expect(find.text('A2B3C4'),findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton,'Kapat'));
    await tester.pumpAndSettle();
    expect(find.text('A2B3C4'),findsNothing);
    expect(calls,1);
  });

  testWidgets('unknown outcome is sanitized and not retried in dialog', (tester) async {
    tester.view.physicalSize=const Size(1200,1000);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.reset);
    var calls=0;
    await open(tester, ({required plan,required revalidate,required email,required password,required totpCode}) async {
      calls++;
      throw StateError('synthetic-secret-that-must-not-render');
    });
    await fill(tester);
    await tester.tap(find.byKey(const ValueKey('cloud-invite-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cloud-invite-error')),findsOneWidget);
    expect(find.textContaining('synthetic-secret'),findsNothing);
    expect(find.byKey(const ValueKey('cloud-invite-submit')),findsNothing);
    expect(calls,1);
  });
}
