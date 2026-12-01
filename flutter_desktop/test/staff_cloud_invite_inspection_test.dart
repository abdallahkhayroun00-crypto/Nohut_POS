import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_account_link_plan.dart';
import 'package:nohut_falafel_desktop/staff_cloud_invite_inspection.dart';

CloudAccountLinkPlan samplePlan(){
  final user=<String,dynamic>{'userId':'sample','username':'sample_staff','employeeId':12,
    'role':'Personel','active':true,'isOwner':false,'grants':['tables.view']};
  return CloudAccountLinkPlan.prepare(user:user,users:[user],employees:[{'id':12,'active':true}]);
}

void main(){
  for(final state in ['pending','not_found','conflict']){
    testWidgets('inspection $state never exposes a renewal action',(tester)async{
      tester.view.physicalSize=const Size(1200,1000);
      tester.view.devicePixelRatio=1;
      addTearDown(tester.view.reset);
      var calls=0;
      await tester.pumpWidget(MaterialApp(home:Scaffold(body:Builder(builder:(context)=>
        TextButton(onPressed:()=>showStaffCloudInviteInspection(context,plan:samplePlan(),
          revalidate:samplePlan,inspect:({required plan,required revalidate,required email,
            required password,required totpCode})async{
              calls++;
              expect(plan.employeeId,12);
              expect(email,'owner@example.invalid');
              expect(totpCode,'123456');
              return state;
            }),child:const Text('Open'))))));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('inspect-owner-email')),'owner@example.invalid');
      await tester.enterText(find.byKey(const ValueKey('inspect-owner-password')),'synthetic-pass');
      await tester.enterText(find.byKey(const ValueKey('inspect-owner-totp')),'123456');
      await tester.tap(find.byKey(const ValueKey('inspect-invite-submit')));
      await tester.pumpAndSettle();
      expect(find.text(staffInviteStatusLabels[state]!),findsOneWidget);
      expect(find.byKey(const ValueKey('inspect-owner-password')),findsNothing);
      expect(find.byKey(const ValueKey('inspect-invite-submit')),findsNothing);
      expect(find.text('Kodu oluştur'),findsNothing);
      expect(calls,1);
    });
  }
}
