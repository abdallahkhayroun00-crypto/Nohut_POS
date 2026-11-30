// Explicit one-operation owner MFA dialog. Never stores credentials or tokens.
// Only mount after the shared integration endpoints are deployed and verified.
import 'dart:io';
import 'package:flutter/material.dart';
import 'agent_provisioning.dart';
import 'agent_setup_ui.dart';
import 'windows_agent_setup.dart';
import 'windows_vault.dart';
import 'supabase_agent_transport.dart';
import 'trendyol_saved_config.dart';
import 'trendyol_go_readonly.dart';

const sharedIntegrationImportEnabled=bool.fromEnvironment('NOHUT_SHARED_INTEGRATION_IMPORT',defaultValue:false);

Future<int> confirmSavedIntegrationImport(BuildContext context,{
 required File agentFile,required String databaseFile,
 required TgoWindowsVault trendyolVault,required bool google,
}) async {
 final vault=WindowsVault(agentFile);
 final agent=await AgentCredentials.load(vault);
 final state=FileProvisioningState(File('${agentFile.path}.device'));
 final device=await state.deviceId();
 if(agent==null||device==null||device.isEmpty)throw const SavedConfigFailure('denied');
 if(!context.mounted)throw const SavedConfigFailure('cancelled');
 final result=await showDialog<int>(context:context,barrierDismissible:false,
   builder:(_)=>_OwnerIntegrationDialog(run:(email,password,totp) async {
     final provisioner=AgentProvisioner(secrets:WindowsAgentSecrets(vault),state:state);
     try {
       return await provisioner.withOwnerMfa<int>(url:agent.url,publishableKey:agent.publishableKey,
        email:email,password:password,totpCode:totp,action:(access) async {
          await provisioner.bindIntegrationSession(agent:agent,deviceId:device,access:access);
          final importer=google
           ?TrendyolSavedConfigImport.google(agent:agent,databaseFile:databaseFile,ownerAccess:() async=>access,deviceId:device)
           :TrendyolSavedConfigImport.fromVault(agent:agent,vault:trendyolVault,ownerAccess:() async=>access,deviceId:device);
          return importer.importExisting();
        });
     } finally { provisioner.close(); }
   }));
 if(result==null)throw const SavedConfigFailure('cancelled');
 return result;
}

class _OwnerIntegrationDialog extends StatefulWidget {
 const _OwnerIntegrationDialog({required this.run});
 final Future<int> Function(String,String,String) run;
 @override
 State<_OwnerIntegrationDialog> createState()=>_OwnerIntegrationDialogState();
}
class _OwnerIntegrationDialogState extends State<_OwnerIntegrationDialog>{
 final email=TextEditingController(),password=TextEditingController(),totp=TextEditingController();
 bool busy=false;
 String? error;
 @override
 void dispose(){email.dispose();password.dispose();totp.dispose();super.dispose();}
 Future<void> _submit() async {
  if(busy)return;
  final e=email.text.trim(),p=password.text,t=totp.text.trim();
  password.clear();totp.clear();
  setState((){busy=true;error=null;});
  try{final result=await widget.run(e,p,t);if(mounted)Navigator.pop(context,result);}
  catch(ex){if(mounted)setState(()=>error=ex is ProvisioningException?provisioningMessage(ex):savedConfigMessage(ex));}
  finally{if(mounted)setState(()=>busy=false);}
 }
 @override
 Widget build(BuildContext context)=>PopScope(canPop:!busy,child:AlertDialog(
 title:const Text('İşletme sahibi doğrulaması'),
 content:SizedBox(width:400,child:Column(mainAxisSize:MainAxisSize.min,children:[
 const Text('Kayıtlı entegrasyon bilgilerini korumak için bir kez sahip hesabınızla doğrulayın. API anahtarlarını yeniden girmeniz gerekmez.'),
 TextField(controller:email,enabled:!busy,keyboardType:TextInputType.emailAddress,autocorrect:false,decoration:const InputDecoration(labelText:'Sahip e-postası')),
 TextField(controller:password,enabled:!busy,obscureText:true,enableSuggestions:false,autocorrect:false,decoration:const InputDecoration(labelText:'Şifre')),
 TextField(controller:totp,enabled:!busy,obscureText:true,enableSuggestions:false,autocorrect:false,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Doğrulama kodu (6 hane)')),
 if(error!=null)Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
 if(busy)const LinearProgressIndicator(),
 ])),actions:[TextButton(onPressed:busy?null:()=>Navigator.pop(context),child:const Text('Vazgeç')),
 FilledButton(onPressed:busy?null:_submit,child:const Text('Doğrula ve kaydet'))]));
}
