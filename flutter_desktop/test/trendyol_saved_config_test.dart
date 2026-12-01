import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/trendyol_saved_config.dart';
import 'package:nohut_falafel_desktop/trendyol_go_readonly.dart';
import 'package:nohut_falafel_desktop/supabase_agent_transport.dart';

final agent=AgentCredentials(url:Uri.parse('https://example.invalid'),
 publishableKey:'sb_publishable_synthetic_only', token:List.filled(64,'a').join(),
 restaurantId:'71000000-0000-4000-8000-000000000001',
 authorityEpoch:'71000000-0000-4000-8000-000000000002');
const device='71000000-0000-4000-8000-000000000003';
const synthetic=TgoCredentials('123','fake-key','fake-secret','synthetic@example.invalid');

void main(){
 test('reads saved credentials and sends only after owner authentication; no re-entry',() async {
  var reads=0, auth=0;final actions=<String>[];
  final importer=TrendyolSavedConfigImport(agent:agent,deviceId:device,
   readSaved:() async {reads++;return synthetic;},
   ownerAccess:() async {auth++;return 'synthetic-owner-access';},
   send:(url,headers,body) async {
    expect(url.toString(),'https://example.invalid/functions/v1/trendyol-shared-config');
    expect(headers['Authorization'],'Bearer synthetic-owner-access');
    expect(headers['x-nohut-device-id'],device);
    final m=jsonDecode(body) as Map;actions.add(m['action'] as String);
    if(m['action']=='status'){
     expect(m.containsKey('config'),false);
     return(status:200,body:'{"version":1,"status":"ok","configured":false,"revision":0}');
    }
    expect(m['expectedRevision'],0);
    expect(m['config'],{'supplierId':'123','apiKey':'fake-key','apiSecret':'fake-secret','executorUser':'synthetic@example.invalid'});
    return(status:200,body:'{"version":1,"status":"ok","configured":true,"revision":1}');
   });
  expect(await importer.importExisting(),1);
  expect(reads,1);expect(auth,1);expect(actions,['status','save']);
 });
 test('existing cloud configuration cannot be silently replaced',() async {
  var sends=0;
  final importer=TrendyolSavedConfigImport(agent:agent,deviceId:device,
    readSaved:() async=>synthetic,ownerAccess:() async=>'synthetic-owner',
    send:(url,headers,body) async {sends++;return(status:200,body:'{"version":1,"status":"ok","configured":true,"revision":2}');});
  await expectLater(importer.importExisting(),throwsA(isA<SavedConfigFailure>().having((e)=>e.code,'code','already_configured')));
  expect(sends,1);
 });
 test('missing local config never authenticates or sends',() async {
  final importer=TrendyolSavedConfigImport(agent:agent,deviceId:device,
   readSaved:() async=>null,ownerAccess:() async{fail('unexpected auth');},
   send:(url,headers,body) async{fail('unexpected HTTP');});
  await expectLater(importer.importExisting(),throwsA(isA<SavedConfigFailure>().having((e)=>e.code,'code','local_config_missing')));
 });
 test('untrusted origin rejected; failed HTTP does not leak provider response',() async {
  final importer=TrendyolSavedConfigImport(agent:agent,deviceId:device,
   readSaved:() async=>synthetic,ownerAccess:() async=>'synthetic-owner',
   send:(url,headers,body) async=> (status:503,body:'sensitive upstream error'));
  await expectLater(importer.importExisting(),throwsA(isA<SavedConfigFailure>().having((e)=>e.toString(),'safe error','Trendyol cloud: unavailable')));
  expect(()=>TrendyolSavedConfigImport(agent:AgentCredentials(url:Uri.parse('http://example.invalid'),publishableKey:agent.publishableKey,token:agent.token,restaurantId:agent.restaurantId,authorityEpoch:agent.authorityEpoch),deviceId:device,readSaved:() async=>synthetic,ownerAccess:() async=>''),throwsA(isA<SavedConfigFailure>()));
 });
}
