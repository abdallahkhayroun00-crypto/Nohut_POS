import test from 'node:test';
import assert from 'node:assert/strict';
import {createOwnerImportHandler} from './shared-owner-auth.mjs';
const user='72000000-0000-4000-8000-000000000001',device='73000000-0000-4000-8000-000000000001',session='74000000-0000-4000-8000-000000000001',tenant='71000000-0000-4000-8000-000000000001';
const identity={status:'ok',aal:'aal2',user_id:user,device_id:device,session_id:session,restaurant_id:tenant,permission_version:1};
const req=(body,headers={})=>new Request('https://example.invalid',{method:'POST',headers:{Authorization:'Bearer '+ 'a'.repeat(40),'x-nohut-agent-token':'a'.repeat(64),'x-nohut-device-id':device,...headers},body:JSON.stringify({version:1,...body})});
function fixture({response=identity,guard=true,revokeOnSave=false}={}){
 let writes=0,reads=0,checks=0,rpcs=0;
 const sql=async(strings,...args)=>{
 const q=strings.join('?');
 if(q.includes('shared_integration_owner_guard')){checks++;assert.equal(args[1],device);assert.equal(args[4],tenant);return [{ok:guard&&(!revokeOnSave||checks<4)}];}
 if(q.includes('select revision')){reads++;return [];}
 if(q.includes('insert into')){writes++;return [{revision:1}];}
 throw Error('unexpected query');
 };
 sql.begin=async f=>f(sql);
 const handler=createOwnerImportHandler({projectUrl:'https://synthetic.supabase.co',publishableKey:'synthetic-public',sql,cipher:{seal:async()=>({iv:'fake',ciphertext:'fake'})},provider:'google-business',enabled:true,createClient:()=>({getStores:async()=>({ok:true,matched:{id:'456'}})}),fetchImpl:async(url,opts)=>{
 rpcs++;assert.equal(url.href,'https://synthetic.supabase.co/rest/v1/rpc/nohut_shared_integration_bind');assert.equal(opts.redirect,'error');assert.deepEqual(JSON.parse(opts.body),{p_device_id:device,p_agent_token:'a'.repeat(64)});return Response.json(response);
 }});
 return {handler,stats:()=>({writes,reads,checks,rpcs})};
}
test('verified owner RPC plus agent check, no caller-provided identity',async()=>{
 const f=fixture();
 assert.equal((await f.handler(req({action:'status'}))).status,200);
 assert.equal(f.stats().reads,1);
 assert.equal((await f.handler(req({action:'status',restaurantId:tenant}))).status,400);
});
test('deny missing MFA, foreign device, revoked agent before storage',async()=>{
 for(const options of [{response:{...identity,aal:'aal1'}},{response:{...identity,device_id:tenant}},{guard:false}]){
  const f=fixture(options);assert.equal((await f.handler(req({action:'status'}))).status,403);assert.equal(f.stats().reads,0);
 }
});
test('recheck inside write transaction after provider verification',async()=>{
 const f=fixture({revokeOnSave:true});
 const r=await f.handler(req({action:'save',expectedRevision:0,config:{clientId:'test.apps.googleusercontent.com',clientSecret:'fake-secret',refresh:'fake-refresh',account:'123',location:'456'}}));
 assert.equal(r.status,503);assert.equal(f.stats().writes,0);
});

test('secondary Windows uses only read-only authorization and cannot save',async()=>{
 let calls=0,sqlCalls=0;
 const sql=async(strings,...args)=>{
  sqlCalls++;assert.match(strings.join('?'),/integration_secondary_read/);
  assert.equal(args[0],'b'.repeat(64));assert.equal(args[1],device);
  return [{result:null}];
 };
 sql.begin=async f=>f(sql);
 const handler=createOwnerImportHandler({projectUrl:'https://synthetic.supabase.co',publishableKey:'synthetic-public',sql,cipher:{},provider:'google-business',enabled:true,restrictedRuntime:true,createClient:()=>{throw Error('unexpected provider call');},fetchImpl:async(url,opts)=>{
  calls++;assert.match(url.href,/nohut_shared_secondary_bind$/);assert.deepEqual(JSON.parse(opts.body),{p_device_id:device,p_device_token:'b'.repeat(64)});return Response.json(identity);
 }});
 const headers={'x-nohut-agent-token':'','x-nohut-secondary-token':'b'.repeat(64)};
 const r=await handler(req({action:'status'},headers));
 assert.equal(r.status,200);assert.deepEqual(await r.json(),{version:1,status:'ok',configured:false,revision:0});
 assert.equal((await handler(req({action:'save',expectedRevision:0,config:{}},headers))).status,403);
 assert.equal((await handler(req({action:'status'},{...headers,'x-nohut-agent-token':'a'.repeat(64)}))).status,403);
 assert.equal(calls,1);assert.equal(sqlCalls,3);
});
