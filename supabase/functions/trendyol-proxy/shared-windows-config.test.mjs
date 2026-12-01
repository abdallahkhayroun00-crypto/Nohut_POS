// Synthetic tests only. No external network or real credentials.
import test from 'node:test';
import assert from 'node:assert/strict';
import {webcrypto} from 'node:crypto';
import {createConfigCipher,createSharedWindowsConfigHandler} from './shared-windows-config.mjs';
const tenant='71000000-0000-4000-8000-000000000001';
const other='71000000-0000-4000-8000-000000000002';
const config={supplierId:'123',apiKey:'synthetic-key',apiSecret:'synthetic-secret',executorUser:'synthetic-user',pinnedStoreId:'456'};
const actor={restaurantId:tenant,userId:'synthetic-owner',client:'windows',trusted:true,owner:true,aal:'aal2'};
function req(body){return new Request('https://example.invalid/shared',{method:'POST',body:JSON.stringify({version:1,...body})});}
async function fixture(){
 const rows=new Map();let current=actor;let calls=0;
 const cipher=await createConfigCipher(new Uint8Array(32).fill(7),webcrypto);
 const handler=createSharedWindowsConfigHandler({
  enabled:true,cipher,authorize:async()=>current,
  storage:{read:async t=>rows.get(t),compareAndSet:async(t,rev,row)=>{
   if((rows.get(t)?.revision??0)!==rev)return false;rows.set(t,row);return true;}},
  createClient:c=>({getStores:async()=>{calls++;assert.equal(c.apiSecret,'synthetic-secret');return {ok:true,matched:{id:'456',workingStatus:'OPEN'}};}})
 });
 return {handler,rows,cipher,setActor:a=>{current=a;},calls:()=>calls};
}
test('save once, encrypted store, another trusted Windows reads status and verifies without credentials',async()=>{
 const f=await fixture();
 let r=await f.handler(req({action:'save',expectedRevision:0,config}));assert.equal(r.status,200);
 assert.deepEqual(await r.json(),{version:1,status:'ok',configured:true,revision:1});
 const stored=f.rows.get(tenant);
 assert.equal(stored.revision,1);assert.ok(stored.iv&&stored.ciphertext);
 assert.ok(!JSON.stringify(stored).includes(config.apiSecret));
 f.setActor({...actor,userId:'second-windows',owner:false,aal:'aal1'});
 r=await f.handler(req({action:'status'}));assert.equal(r.status,200);
 assert.deepEqual(await r.json(),{version:1,status:'ok',configured:true,revision:1});
 assert.equal(f.calls(),1);
 r=await f.handler(req({action:'verify'}));assert.equal(r.status,200);
 assert.deepEqual(await r.json(),{version:1,status:'ok',configured:true,revision:1,workingStatus:'OPEN'});
 assert.equal(f.calls(),2);
});
test('deny phone, untrusted device, non-owner save, missing MFA and cross-tenant access',async()=>{
 const f=await fixture();
 for(const a of [{...actor,client:'yonetici'},{...actor,trusted:false},{...actor,owner:false},{...actor,aal:'aal1'}]){
  f.setActor(a);assert.equal((await f.handler(req({action:'save',expectedRevision:0,config}))).status,403);
 }
 assert.equal(f.calls(),0);
 f.setActor(actor);assert.equal((await f.handler(req({action:'save',expectedRevision:0,config}))).status,200);
 f.setActor({...actor,restaurantId:other});
 assert.deepEqual(await (await f.handler(req({action:'status'}))).json(),{version:1,status:'ok',configured:false,revision:0});
 assert.equal((await f.handler(req({action:'verify'}))).status,404);
});
test('reject stale update, identity override, tampering and tenant/revision substitution',async()=>{
 const f=await fixture();
 assert.equal((await f.handler(req({action:'save',expectedRevision:0,config}))).status,200);
 assert.equal((await f.handler(req({action:'save',expectedRevision:0,config}))).status,409);
 assert.equal((await f.handler(req({action:'status',restaurantId:other}))).status,400);
 const row=f.rows.get(tenant);
 await assert.rejects(f.cipher.open(other,1,row));
 await assert.rejects(f.cipher.open(tenant,2,row));
 await assert.rejects(f.cipher.open(tenant,1,{...row,ciphertext:(row.ciphertext[0]==='0'?'1':'0')+row.ciphertext.slice(1)}));
 assert.equal(f.calls(),1);
});
test('disabled by default and no polling or mutation action',async()=>{
 const f=await fixture();
 assert.equal((await f.handler(req({action:'poll'}))).status,400);
 assert.equal((await f.handler(req({action:'execute'}))).status,400);
 const off=createSharedWindowsConfigHandler({});
 assert.equal((await off(req({action:'status'}))).status,503);
 assert.equal(f.calls(),0);
});

test('shared verify rechecks access and exact configuration after provider response for both providers',async()=>{
 for(const provider of ['trendyol','google-business']){
  for(const change of ['none','revoked','other-user','revision','envelope','removed']){
   const cipher=await createConfigCipher(new Uint8Array(32).fill(7),webcrypto,provider);
   const input=provider==='trendyol'?config:{clientId:'test.apps.googleusercontent.com',clientSecret:'fake-secret',refresh:'fake-refresh',account:'123',location:'456'};
   let row={revision:1,...await cipher.seal(tenant,1,input)}, current=actor, checks=0, reads=0;
   const handler=createSharedWindowsConfigHandler({provider,enabled:true,cipher,
    authorize:async()=>{checks++;return current;},
    storage:{read:async()=>{reads++;return row;},compareAndSet:async()=>{throw Error('verify must not write');}},
    createClient:()=>({getStores:async()=>{
     if(change==='revoked')current=null;
     if(change==='other-user')current={...actor,userId:'other'};
     if(change==='revision')row={...row,revision:2};
     if(change==='envelope')row={...row,iv:'changed'};
     if(change==='removed')row=null;
     return {ok:true,matched:{id:'456',workingStatus:'OPEN'}};
    }})
   });
   const res=await handler(req({action:'verify'}));
   assert.equal(res.status,change==='none'?200:['revoked','other-user'].includes(change)?403:409,provider+':'+change);
   assert.equal(checks,2);
   assert.equal(reads,['revoked','other-user'].includes(change)?1:2);
   assert.equal(res.headers.get('cache-control'),'no-store');
   const body=await res.json();
   if(change!=='none'){assert.equal(body.configured,undefined);assert.equal(body.workingStatus,undefined);}
  }
 }
});
