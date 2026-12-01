import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_account_link_plan.dart';
import 'package:nohut_falafel_desktop/staff_cloud_invite_renewal.dart';

CloudAccountLinkPlan samplePlan(){
  final user=<String,dynamic>{'userId':'sample','username':'sample_staff','employeeId':12,
    'role':'Personel','active':true,'isOwner':false,'grants':['tables.view']};
  return CloudAccountLinkPlan.prepare(user:user,users:[user],employees:[{'id':12,'active':true}]);
}

void main(){
  for(final loseAck in [false,true]){
    testWidgets('renewal requires fresh confirmation and never retries ($loseAck)',(tester)async{
      tester.view.physicalSize=const Size(1200,1000);
      tester.view.devicePixelRatio=1;
      addTearDown(tester.view.reset);
      const old='60000000-0000-4000-8000-000000000006';
      var previews=0,renews=0;
      final StaffCloudInviteRenewal renewal=(
        preview:({required plan,required revalidate,required email,required password,required totpCode})async{
          previews++;
          expect(totpCode,'123456');
          return (inviteId:old,state:'pending');
        },
        renew:({required plan,required revalidate,required expectedInviteId,required confirmed,
          required email,required password,required totpCode})async{
          renews++;
          expect(expectedInviteId,old);
          expect(confirmed,isTrue);
          expect(totpCode,'654321');
          if(loseAck)throw StateError('synthetic-secret-not-rendered');
          return (code:'C2D3E4',expiresAt:DateTime.now().toUtc().add(const Duration(hours:72)));
        },
      );
      await tester.pumpWidget(MaterialApp(home:Scaffold(body:Builder(builder:(context)=>
        TextButton(onPressed:()=>showStaffCloudInviteRenewal(context,plan:samplePlan(),
          revalidate:samplePlan,renewal:renewal),child:const Text('Open'))))));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      Future<void> fill(String code)async{
        await tester.enterText(find.byKey(const ValueKey('renew-owner-email')),'owner@example.invalid');
        await tester.enterText(find.byKey(const ValueKey('renew-owner-password')),'synthetic-password');
        await tester.enterText(find.byKey(const ValueKey('renew-owner-totp')),code);
        await tester.pump();
      }
      await fill('123456');
      await tester.tap(find.byKey(const ValueKey('renew-invite-submit')));
      await tester.pumpAndSettle();
      expect(previews,1);
      expect(renews,0);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('renew-owner-password'))).controller!.text,isEmpty);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('renew-invite-submit'))).onPressed,isNull);
      await tester.ensureVisible(find.byKey(const ValueKey('renew-invite-confirm')));
      await tester.tap(find.byKey(const ValueKey('renew-invite-confirm')));
      await fill('654321');
      await tester.tap(find.byKey(const ValueKey('renew-invite-submit')));
      await tester.pumpAndSettle();
      expect(renews,1);
      expect(find.byKey(const ValueKey('renew-invite-submit')),findsNothing);
      expect(find.byKey(const ValueKey('renew-owner-password')),findsNothing);
      if(loseAck){
        expect(find.byKey(const ValueKey('renew-invite-error')),findsOneWidget);
        expect(find.textContaining('synthetic-secret'),findsNothing);
      }else{
        expect(find.text('C2D3E4'),findsOneWidget);
      }
    });
  }
}
