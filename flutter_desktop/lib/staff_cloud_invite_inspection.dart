/// Owner-authorized read-only invitation reconciliation. Never issues a code.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'agent_provisioning.dart';
import 'cloud_account_link_plan.dart';

typedef StaffCloudInviteInspector = Future<String> Function({
  required CloudAccountLinkPlan plan,
  required CloudAccountLinkPlan Function() revalidate,
  required String email,
  required String password,
  required String totpCode,
});

const staffInviteStatusLabels = <String,String>{
  'not_found':'Bulunamadı',
  'pending':'Beklemede',
  'locked':'Kilitli',
  'expired':'Süresi doldu',
  'revoked':'İptal edildi',
  'account_active':'Hesap aktif',
  'account_inactive':'Hesap pasif',
  'conflict':'Çakışma',
};

Future<void> showStaffCloudInviteInspection(BuildContext context,{
  required CloudAccountLinkPlan plan,
  required CloudAccountLinkPlan Function() revalidate,
  required StaffCloudInviteInspector inspect,
}) => showDialog<void>(context:context,barrierDismissible:false,
  builder:(_) => StaffCloudInviteInspectionDialog(plan:plan,revalidate:revalidate,inspect:inspect));

class StaffCloudInviteInspectionDialog extends StatefulWidget {
  const StaffCloudInviteInspectionDialog({super.key,required this.plan,
    required this.revalidate,required this.inspect});
  final CloudAccountLinkPlan plan;
  final CloudAccountLinkPlan Function() revalidate;
  final StaffCloudInviteInspector inspect;
  @override
  State<StaffCloudInviteInspectionDialog> createState()=>_StaffCloudInviteInspectionDialogState();
}

class _StaffCloudInviteInspectionDialogState extends State<StaffCloudInviteInspectionDialog> {
  final _email=TextEditingController(),_password=TextEditingController(),_totp=TextEditingController();
  bool _busy=false,_attempted=false;
  String? _status,_error;

  @override
  void dispose(){
    _email.dispose();_password.dispose();_totp.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if(_busy||_attempted)return;
    final email=_email.text.trim(),password=_password.text,totp=_totp.text.trim();
    if(email.isEmpty||password.isEmpty||!RegExp(r'^[0-9]{6}$').hasMatch(totp)){
      setState(()=>_error='Sahip e-postası, şifre ve 6 haneli MFA kodu gerekli.');
      return;
    }
    setState((){_busy=true;_attempted=true;_error=null;});
    _email.clear();_password.clear();_totp.clear();
    FocusScope.of(context).unfocus();
    try{
      final state=await widget.inspect(plan:widget.plan,revalidate:widget.revalidate,
        email:email,password:password,totpCode:totp);
      if(!mounted)return;
      if(!staffInviteStatusLabels.containsKey(state)){
        throw const ProvisioningException('cloud_invite_reconciliation_required');
      }
      setState(()=>_status=state);
    }catch(e){
      if(!mounted)return;
      setState(()=>_error=e is ProvisioningException?provisioningMessage(e):
        'Davet durumu doğrulanamadı.');
    }finally{
      if(mounted)setState(()=>_busy=false);
    }
  }

  @override
  Widget build(BuildContext context)=>PopScope(canPop:!_busy,child:AlertDialog(
    title:const Text('Davet Durumunu Kontrol Et'),
    content:SizedBox(width:420,child:SingleChildScrollView(child:Column(
      mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,
      children:[
        Text('Bulut kullanıcı adı: ${widget.plan.cloudUsername}'),
        Text('Personel ID: ${widget.plan.employeeId}'),
        const SizedBox(height:12),
        const Text('Salt okunur kontrol. Yeni kod oluşturulmaz, yerel kayıtlar değişmez.'),
        if(!_attempted)...[
          TextField(key:const ValueKey('inspect-owner-email'),controller:_email,
            autocorrect:false,enableSuggestions:false,keyboardType:TextInputType.emailAddress,
            decoration:const InputDecoration(labelText:'Sahip e-posta adresi')),
          TextField(key:const ValueKey('inspect-owner-password'),controller:_password,
            obscureText:true,autocorrect:false,enableSuggestions:false,
            decoration:const InputDecoration(labelText:'Şifre')),
          TextField(key:const ValueKey('inspect-owner-totp'),controller:_totp,
            obscureText:true,autocorrect:false,enableSuggestions:false,
            keyboardType:TextInputType.number,maxLength:6,
            inputFormatters:[FilteringTextInputFormatter.digitsOnly],
            decoration:const InputDecoration(labelText:'6 haneli MFA kodu')),
        ],
        if(_busy)const LinearProgressIndicator(),
        if(_status!=null)...[
          const SizedBox(height:12),
          Text(staffInviteStatusLabels[_status]!,key:const ValueKey('inspect-invite-status'),
            style:Theme.of(context).textTheme.titleLarge),
          const Text('Bu sonuç yalnızca kontrol anındaki durumu gösterir. Yeni davet oluşturma izni vermez.'),
          if(_status=='pending')const Text('Mevcut kod tekrar gösterilemez.'),
        ],
        if(_error!=null)Text(_error!,key:const ValueKey('inspect-invite-error'),
          style:TextStyle(color:Theme.of(context).colorScheme.error)),
      ],
    ))),
    actions:[
      TextButton(onPressed:_busy?null:()=>Navigator.of(context).pop(),child:const Text('Kapat')),
      if(!_attempted)FilledButton(key:const ValueKey('inspect-invite-submit'),
        onPressed:_submit,child:const Text('Durumu kontrol et')),
    ],
  ));
}
