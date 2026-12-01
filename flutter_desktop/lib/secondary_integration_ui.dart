// Gated secondary enrollment UI. Displays fingerprint only, not device secret.
// Enrollment ticket from existing trusted owner channel is still required.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'agent_provisioning.dart';
import 'agent_setup_ui.dart';
import 'windows_agent_setup.dart';
import 'windows_vault.dart';
import 'supabase_agent_transport.dart';
import 'secondary_integration_identity.dart';

class SecondaryIntegrationPanel extends StatefulWidget{
 const SecondaryIntegrationPanel({super.key,required this.agentFile});
 final File agentFile;
 @override
 State<SecondaryIntegrationPanel> createState()=>_SecondaryIntegrationPanelState();
}
class _SecondaryIntegrationPanelState extends State<SecondaryIntegrationPanel>{
 final email=TextEditingController(),password=TextEditingController(),totp=TextEditingController(),ticket=TextEditingController(),approval=TextEditingController();
 SecondaryIntegrationIdentity? identity;
 bool busy=false;
 String? message;
 List<Map<String,dynamic>> reviews=[];
 String? nextReviewPage;
 @override
 void dispose(){for(final c in [email,password,totp,ticket,approval]){c.dispose();}super.dispose();}
 WindowsVault get secondaryVault=>WindowsVault(File('${widget.agentFile.path}.secondary.dpapi'));
 Future<void> run(bool primary,{bool? verifyGoogle,bool summary=false,bool reviewPage=false,bool more=false}) async {
  if(busy)return;
  final e=email.text.trim(),p=password.text,t=totp.text.trim(),tk=ticket.text.trim(),code=approval.text.trim();
  password.clear();totp.clear();ticket.clear();
  final pageToken=more?nextReviewPage:null;
  setState((){busy=true;message=null;reviews=[];nextReviewPage=null;});
  final vault=WindowsVault(widget.agentFile);
  final state=FileProvisioningState(File('${widget.agentFile.path}.device'));
  final client=AgentProvisioner(secrets:WindowsAgentSecrets(vault),state:state);
  try{
   if(primary){
    final agent=await AgentCredentials.load(vault),device=await state.deviceId();
    if(agent==null||device==null)throw const ProvisioningException('not_owner_or_mfa');
    final parsed=SecondaryIntegrationIdentity.parseApprovalCode(code);
    await client.withOwnerMfa<void>(url:agent.url,publishableKey:agent.publishableKey,email:e,password:p,totpCode:t,
     action:(access)=>client.approveSecondaryIntegrationDevice(agent:agent,primaryDevice:device,access:access,secondaryDevice:parsed.deviceId,fingerprint:parsed.fingerprint));
    if(mounted)setState(()=>message='Ek cihaz onaylandı.');
   }else if(reviewPage){
    if(!secondaryVault.exists)throw const ProvisioningException('not_owner_or_mfa');
    final id=SecondaryIntegrationIdentity.loadOrCreate(secondaryVault);
    final url=Uri.parse(nohutSupabaseUrl);
    final result=await client.withOwnerMfa(url:url,publishableKey:nohutSupabasePublishableKey,email:e,password:p,totpCode:t,
      action:(access)=>client.secondaryGoogleReviewPage(url:url,publishableKey:nohutSupabasePublishableKey,access:access,deviceId:id.deviceId,proof:id.proof,pageToken:pageToken));
    if(mounted)setState((){reviews=result.rows;nextReviewPage=result.next;message=reviews.isEmpty?'Yorum bulunamadı.':'Google API · Canlı yorumlar';});
   }else if(summary){
    if(!secondaryVault.exists)throw const ProvisioningException('not_owner_or_mfa');
    final id=SecondaryIntegrationIdentity.loadOrCreate(secondaryVault);
    final url=Uri.parse(nohutSupabaseUrl);
    final result=await client.withOwnerMfa(url:url,publishableKey:nohutSupabasePublishableKey,email:e,password:p,totpCode:t,
      action:(access)=>client.secondaryGoogleSummary(url:url,publishableKey:nohutSupabasePublishableKey,access:access,deviceId:id.deviceId,proof:id.proof));
    if(mounted)setState(()=>message='Google · ${result.count} yorum · ${result.rating?.toStringAsFixed(1)??"—"} / 5');
   }else if(verifyGoogle!=null){
    if(!secondaryVault.exists)throw const ProvisioningException('not_owner_or_mfa');
    final id=SecondaryIntegrationIdentity.loadOrCreate(secondaryVault);
    final url=Uri.parse(nohutSupabaseUrl);
    final ok=await client.withOwnerMfa<bool>(url:url,publishableKey:nohutSupabasePublishableKey,email:e,password:p,totpCode:t,
      action:(access)=>client.verifySecondaryIntegration(url:url,publishableKey:nohutSupabasePublishableKey,access:access,deviceId:id.deviceId,proof:id.proof,google:verifyGoogle));
    if(mounted)setState(()=>message=ok?'Bulut bağlantısı doğrulandı.':'Bulutta kayıtlı bağlantı yok.');
   }else{
    // Never enroll a secondary as the primary cashier.
    if(await AgentCredentials.load(vault)!=null)throw const ProvisioningException('not_owner_or_mfa');
    final id=SecondaryIntegrationIdentity.loadOrCreate(secondaryVault);
    if(mounted)setState(()=>identity=id);
    final url=Uri.parse(nohutSupabaseUrl);
    await client.withOwnerMfa<void>(url:url,publishableKey:nohutSupabasePublishableKey,email:e,password:p,totpCode:t,
     action:(access)=>client.registerSecondaryIntegrationDevice(url:url,publishableKey:nohutSupabasePublishableKey,access:access,deviceId:id.deviceId,ticket:tk));
    if(mounted)setState(()=>message='Cihaz kaydedildi. Onay kodunu ana Windows cihazında doğrulayın.');
   }
  }catch(ex){if(mounted)setState(()=>message=ex is ProvisioningException?provisioningMessage(ex):'Cihaz işlemi tamamlanamadı. Yerel kayıtlar korundu.');}
  finally{client.close();if(mounted)setState(()=>busy=false);}
 }
 Widget field(TextEditingController controller,String label,{bool secret=false})=>Padding(padding:const EdgeInsets.only(bottom:8),child:TextField(controller:controller,enabled:!busy,obscureText:secret,autocorrect:false,enableSuggestions:false,decoration:InputDecoration(labelText:label)));
 @override
 Widget build(BuildContext context)=>Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
 const Text('Ek Windows · Entegrasyon erişimi',style:TextStyle(fontWeight:FontWeight.bold)),
 const Text('API anahtarları kopyalanmaz. Her ek cihaz ayrı onaylanır. Kurulum bileti gereklidir.'),
 field(email,'Sahip e-postası'),field(password,'Şifre',secret:true),field(totp,'Doğrulama kodu (6 hane)',secret:true),
 field(ticket,'Windows kurulum bileti',secret:true),
 OutlinedButton(onPressed:busy?null:()=>run(false),child:const Text('Ek cihazı kaydet')),
 if(identity!=null)...[
 SelectableText(identity!.approvalCode),
 TextButton(onPressed:()=>Clipboard.setData(ClipboardData(text:identity!.approvalCode)),child:const Text('Onay kodunu kopyala')),
 ],
 OutlinedButton(onPressed:busy?null:()=>run(false,verifyGoogle:false),child:const Text('Trendyol · Bulut bağlantısını doğrula')),
 OutlinedButton(onPressed:busy?null:()=>run(false,verifyGoogle:true),child:const Text('Google · Bulut bağlantısını doğrula')),
 OutlinedButton(onPressed:busy?null:()=>run(false,summary:true),child:const Text('Google · Yorum özetini getir')),
 OutlinedButton(onPressed:busy?null:()=>run(false,reviewPage:true),child:const Text('Google · Yorumları getir')),
 for(final review in reviews) Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
 Text('${review['stars']} / 5',style:const TextStyle(fontWeight:FontWeight.bold)),
 Text(review['comment'] as String),
 if(review['reply']!=null)Text('İşletme yanıtı: ${review['reply']}'),
 ])),
 if(nextReviewPage!=null) OutlinedButton(onPressed:busy?null:()=>run(false,reviewPage:true,more:true),child:const Text('Sonraki 20 yorum')),
 if(reviews.isNotEmpty) TextButton(onPressed:busy?null:()=>setState((){reviews=[];nextReviewPage=null;message=null;}),child:const Text('Yorumları kapat')),
 const Divider(),
 field(approval,'Ek cihaz onay kodu'),
 OutlinedButton(onPressed:busy?null:()=>run(true),child:const Text('Ana Windows · Ek cihazı onayla')),
 if(busy)const LinearProgressIndicator(),
 if(message!=null)Text(message!),
 ])));
}
