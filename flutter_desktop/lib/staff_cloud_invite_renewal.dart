/// Explicit two-step renewal; never reuses owner credentials across steps.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'agent_provisioning.dart';
import 'cloud_account_link_plan.dart';
import 'staff_cloud_invite_inspection.dart';

typedef StaffRenewalPreview = ({String inviteId, String state});
typedef StaffRenewalPreviewer = Future<StaffRenewalPreview> Function({
  required CloudAccountLinkPlan plan,
  required CloudAccountLinkPlan Function() revalidate,
  required String email, required String password, required String totpCode,
});
typedef StaffInviteRenewer = Future<({String code, DateTime expiresAt})> Function({
  required CloudAccountLinkPlan plan,
  required CloudAccountLinkPlan Function() revalidate,
  required String expectedInviteId, required bool confirmed,
  required String email, required String password, required String totpCode,
});
typedef StaffCloudInviteRenewal = ({StaffRenewalPreviewer preview, StaffInviteRenewer renew});

Future<void> showStaffCloudInviteRenewal(BuildContext context,{
  required CloudAccountLinkPlan plan,
  required CloudAccountLinkPlan Function() revalidate,
  required StaffCloudInviteRenewal renewal,
}) => showDialog<void>(context:context,barrierDismissible:false,
  builder:(_)=>StaffCloudInviteRenewalDialog(plan:plan,revalidate:revalidate,renewal:renewal));

class StaffCloudInviteRenewalDialog extends StatefulWidget {
  const StaffCloudInviteRenewalDialog({super.key,required this.plan,
    required this.revalidate,required this.renewal});
  final CloudAccountLinkPlan plan;
  final CloudAccountLinkPlan Function() revalidate;
  final StaffCloudInviteRenewal renewal;
  @override
  State<StaffCloudInviteRenewalDialog> createState()=>_StaffCloudInviteRenewalDialogState();
}

class _StaffCloudInviteRenewalDialogState extends State<StaffCloudInviteRenewalDialog> {
  final _email=TextEditingController(),_password=TextEditingController(),_totp=TextEditingController();
  StaffRenewalPreview? _preview;
  ({String code,DateTime expiresAt})? _receipt;
  bool _busy=false,_attempted=false,_confirmed=false;
  String? _error;

  @override
  void dispose(){
    _email.dispose();_password.dispose();_totp.dispose();
    _preview=null;_receipt=null;
    super.dispose();
  }

  Future<void> _submit() async{
    final preview=_preview;
    if(_busy||_attempted||(preview!=null&&!_confirmed))return;
    final email=_email.text.trim(),password=_password.text,totp=_totp.text.trim();
    if(email.isEmpty||password.isEmpty||!RegExp(r'^[0-9]{6}$').hasMatch(totp)){
      setState(()=>_error='Sahip e-postası, şifre ve 6 haneli MFA kodu gerekli.');
      return;
    }
    setState((){_busy=true;_error=null;if(preview!=null)_attempted=true;});
    _email.clear();_password.clear();_totp.clear();
    FocusScope.of(context).unfocus();
    try{
      if(preview==null){
        final result=await widget.renewal.preview(plan:widget.plan,revalidate:widget.revalidate,
          email:email,password:password,totpCode:totp);
        if(!mounted)return;
        if(!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(result.inviteId)||
          !const {'pending','expired','locked'}.contains(result.state)){
          throw const ProvisioningException('cloud_invite_reconciliation_required');
        }
        setState(()=>_preview=result);
      }else{
        final result=await widget.renewal.renew(plan:widget.plan,revalidate:widget.revalidate,
          expectedInviteId:preview.inviteId,confirmed:true,
          email:email,password:password,totpCode:totp);
        if(!mounted)return;
        if(!RegExp(r'^[A-Z0-9]{6}$').hasMatch(result.code)||
          !result.expiresAt.isAfter(DateTime.now().toUtc())){
          throw const ProvisioningException('cloud_invite_outcome_unknown');
        }
        setState(()=>_receipt=result);
      }
    }catch(e){
      if(!mounted)return;
      setState(()=>_error=e is ProvisioningException?provisioningMessage(e):
        'Davet durumu doğrulanamadı. Yeniden göndermeden önce kontrol edin.');
    }finally{
      if(mounted)setState(()=>_busy=false);
    }
  }

  @override
  Widget build(BuildContext context){
    final preview=_preview,receipt=_receipt;
    return PopScope(canPop:!_busy,child:AlertDialog(
      title:const Text('Aktivasyon Kodunu Yenile'),
      content:SizedBox(width:440,child:SingleChildScrollView(child:Column(
        mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,
        children:[
          Text('Bulut kullanıcı adı: ${widget.plan.cloudUsername}'),
          Text('Personel ID: ${widget.plan.employeeId} · Rol: ${widget.plan.role}'),
          Text('${widget.plan.grants.length} mevcut yetki korunacak.'),
          const SizedBox(height:12),
          if(receipt!=null)...[
            const Text('Yeni kod yalnızca şimdi gösterilir. Eski kod geçersizdir.'),
            SelectableText(receipt.code,key:const ValueKey('renewed-invite-code'),
              style:Theme.of(context).textTheme.headlineMedium),
            Text('Son geçerlilik: ${receipt.expiresAt.toLocal().toString().split('.').first}'),
          ]else if(!_attempted&&!_busy)...[
            if(preview==null)const Text('Önce mevcut daveti doğrulayın. Bu kontrol yeni kod oluşturmaz.')
            else...[
              Text('Davet durumu: ${staffInviteStatusLabels[preview.state]}'),
              const Text('Onaylandığında mevcut kod geçersiz olur. Yerel PIN, cihazlar ve geçmiş kayıtlar değişmez. Yeni MFA koduyla tekrar doğrulayın.'),
              CheckboxListTile(key:const ValueKey('renew-invite-confirm'),contentPadding:EdgeInsets.zero,
                value:_confirmed,onChanged:(v)=>setState(()=>_confirmed=v==true),
                title:const Text('Mevcut davetin yerine yeni kod oluşturulmasını onaylıyorum.')),
            ],
            TextField(key:const ValueKey('renew-owner-email'),controller:_email,
              autocorrect:false,enableSuggestions:false,keyboardType:TextInputType.emailAddress,
              decoration:const InputDecoration(labelText:'Sahip e-posta adresi')),
            TextField(key:const ValueKey('renew-owner-password'),controller:_password,
              obscureText:true,autocorrect:false,enableSuggestions:false,
              decoration:const InputDecoration(labelText:'Şifre')),
            TextField(key:const ValueKey('renew-owner-totp'),controller:_totp,
              obscureText:true,autocorrect:false,enableSuggestions:false,keyboardType:TextInputType.number,
              maxLength:6,inputFormatters:[FilteringTextInputFormatter.digitsOnly],
              decoration:const InputDecoration(labelText:'6 haneli MFA kodu')),
          ],
          if(_busy)const LinearProgressIndicator(),
          if(_error!=null)Text(_error!,key:const ValueKey('renew-invite-error'),
            style:TextStyle(color:Theme.of(context).colorScheme.error)),
          if(_attempted&&receipt==null&&!_busy)
            const Text('Yeni istek göndermeden önce davet durumunu kontrol edin.'),
        ],
      ))),
      actions:[
        TextButton(onPressed:_busy?null:()=>Navigator.of(context).pop(),child:const Text('Kapat')),
        if(!_attempted&&!_busy)FilledButton(key:const ValueKey('renew-invite-submit'),
          onPressed:preview==null||_confirmed?_submit:null,
          child:Text(preview==null?'Mevcut daveti doğrula':'Kodu yenile')),
      ],
    ));
  }
}
