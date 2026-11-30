import test from 'node:test';
import assert from 'node:assert/strict';
import {webcrypto} from 'node:crypto';
import {createConfigCipher,createSharedWindowsConfigHandler} from './shared-windows-config.mjs';
import {createGoogleVerifier} from './google-config-verifier.mjs';
const tenant='11111111-1111-4111-8111-111111111111';
const input={clientId:'test.apps.googleusercontent.com',clientSecret:'fake-secret',refresh:'fake-refresh',account:'123',location:'456'};
test('Google verification and encrypted storage are provider-bound; no secret in response',async()=>{
 const key=new Uint8Array(32).fill(7);
 const cipher=await createConfigCipher(key,webcrypto,'google-business');
 const envelope=await cipher.seal(tenant,1,input);
 assert.deepEqual(await cipher.open(tenant,1,envelope),input);
 await assert.rejects((await createConfigCipher(key,webcrypto)).open(tenant,1,envelope));
 await assert.rejects(cipher.open('22222222-2222-4222-8222-222222222222',1,envelope));
 const calls=[];
 const verifier=createGoogleVerifier(input,{fetchImpl:async(url,opts)=>{
 calls.push(String(url));assert.equal(opts.redirect,'error');
 if(calls.length===1){assert.equal(opts.body.get('refresh_token'),'fake-refresh');return Response.json({access_token:'fake-access'});}
 assert.equal(opts.headers.Authorization,'Bearer fake-access');assert.match(String(url),/accounts\/123\/locations/);
 return Response.json({locations:[{name:'locations/456'}]});
 }});
 assert.deepEqual(await verifier.getStores(),{ok:true,matched:{id:'456'}});
 assert.equal(calls.length,2);
});
test('wrong Google location or revoked grant cannot be verified',async()=>{
 let count=0;
 const verifier=createGoogleVerifier(input,{fetchImpl:async()=>++count===1?Response.json({access_token:'fake-access'}):Response.json({locations:[{name:'locations/999'}]})});
 assert.deepEqual(await verifier.getStores(),{ok:false});
 const revoked=createGoogleVerifier(input,{fetchImpl:async()=>new Response('',{status:401})});
 assert.deepEqual(await revoked.getStores(),{ok:false});
});

test('Google owner saves once and another trusted Windows sees metadata only',async()=>{
 const rows=new Map();
 let actor={restaurantId:tenant,userId:'owner',client:'windows',trusted:true,owner:true,aal:'aal2'};
 const cipher=await createConfigCipher(new Uint8Array(32).fill(7),webcrypto,'google-business');
 const handler=createSharedWindowsConfigHandler({provider:'google-business',enabled:true,cipher,authorize:async()=>actor,
 storage:{read:async t=>rows.get(t),compareAndSet:async(t,rev,row)=>{if((rows.get(t)?.revision??0)!==rev)return false;rows.set(t,row);return true;}},
 createClient:()=>({getStores:async()=>({ok:true,matched:{id:'456'}})})});
 const call=body=>handler(new Request('https://example.invalid',{method:'POST',body:JSON.stringify({version:1,...body})}));
 let r=await call({action:'save',expectedRevision:0,config:input});assert.equal(r.status,200);
 assert.deepEqual(await r.json(),{version:1,status:'ok',configured:true,revision:1});
 assert.ok(!JSON.stringify(rows.get(tenant)).includes('fake-refresh'));
 actor={...actor,userId:'other-windows',owner:false,aal:'aal1'};
 r=await call({action:'verify'});assert.equal(r.status,200);
 assert.deepEqual(await r.json(),{version:1,status:'ok',configured:true,revision:1});
 assert.equal((await call({action:'save',expectedRevision:1,config:input})).status,403);
 actor={...actor,client:'personel'};assert.equal((await call({action:'status'})).status,403);
});

test('Google aggregate response excludes individual reviewer data and tokens',async()=>{
 let calls=0;
 const verifier=createGoogleVerifier(input,{fetchImpl:async(url,opts)=>{
  if(++calls===1)return Response.json({access_token:'synthetic-access'});
  assert.match(String(url),/accounts\/123\/locations\/456\/reviews/);
  assert.equal(new URL(url).searchParams.get('pageSize'),'1');
  return Response.json({totalReviewCount:42,averageRating:4.8,reviews:[{reviewer:{displayName:'Synthetic reviewer'},comment:'Synthetic comment'}]});
 }});
 assert.deepEqual(await verifier.reviewSummary(),{totalReviewCount:42,averageRating:4.8});
});
test('Google summary is scoped to verified Windows and reauthorized after provider read',async()=>{
 const cipher=await createConfigCipher(new Uint8Array(32).fill(7),webcrypto,'google-business');
 const envelope={revision:1,...await cipher.seal(tenant,1,input)};
 let checks=0,deny=false;
 const handler=createSharedWindowsConfigHandler({provider:'google-business',enabled:true,cipher,
 authorize:async()=>{checks++;return deny?null:{restaurantId:tenant,userId:'owner',client:'windows',trusted:true,owner:false,aal:'aal2'};},
 storage:{read:async()=>envelope},createClient:()=>({reviewSummary:async()=>({totalReviewCount:42,averageRating:4.8,extra:'do not return'})})});
 const req=()=>new Request('https://example.invalid',{method:'POST',body:JSON.stringify({version:1,action:'review_summary'})});
 const r=await handler(req());assert.equal(r.status,200);assert.equal(checks,2);
 assert.deepEqual(await r.json(),{version:1,status:'ok',configured:true,revision:1,totalReviewCount:42,averageRating:4.8});
 const revoked=createSharedWindowsConfigHandler({provider:'google-business',enabled:true,cipher,
 authorize:async()=>deny?null:{restaurantId:tenant,userId:'owner',client:'windows',trusted:true},
 storage:{read:async()=>envelope},createClient:()=>({reviewSummary:async()=>{deny=true;return {totalReviewCount:42,averageRating:4.8};}})});
 assert.equal((await revoked(req())).status,403);
});

test('live review pages are bounded, pinned and omit reviewer identity',async()=>{
 let calls=0;
 const client=createGoogleVerifier(input,{fetchImpl:async(url,opts)=>{
  if(++calls===1)return Response.json({access_token:'synthetic'});
  assert.match(String(url),/accounts\/123\/locations\/456\/reviews/);
  assert.equal(new URL(url).searchParams.get('pageSize'),'20');
  assert.equal(new URL(url).searchParams.get('pageToken'),'opaque&token');
  return Response.json({reviews:[{reviewId:'test-1',starRating:'FIVE',comment:'Synthetic review',reviewer:{displayName:'Synthetic identity',profilePhotoUrl:'https://example.invalid'},reviewReply:{comment:'Synthetic reply'},updateTime:'2026-11-30T00:00:00Z'}],nextPageToken:'next'});
 }});
 assert.deepEqual(await client.reviewPage('opaque&token'),{reviews:[{reviewId:'test-1',stars:5,comment:'Synthetic review',reply:'Synthetic reply',updatedAt:'2026-11-30T00:00:00Z'}],nextPageToken:'next'});
});
test('review pages never write storage, never export secrets, deny arbitrary parameters',async()=>{
 const cipher=await createConfigCipher(new Uint8Array(32).fill(7),webcrypto,'google-business');
 const envelope={revision:1,...await cipher.seal(tenant,1,input)};
 let checks=0,reads=0;
 const handler=createSharedWindowsConfigHandler({provider:'google-business',enabled:true,cipher,
 authorize:async()=>{checks++;return {restaurantId:tenant,userId:'owner',client:'windows',trusted:true,owner:false,aal:'aal2'};},
 storage:{read:async()=>{reads++;return envelope;},compareAndSet:async()=>{throw Error('unexpected write');}},
 createClient:()=>({reviewPage:async()=>({reviews:[{reviewId:'test',stars:5,comment:'test',reply:null,updatedAt:null,reviewer:'omit',secret:'omit'}],nextPageToken:null})})});
 const req=body=>new Request('https://example.invalid',{method:'POST',body:JSON.stringify({version:1,action:'review_page',...body})});
 const r=await handler(req({}));assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');
 assert.deepEqual(await r.json(),{version:1,status:'ok',configured:true,revision:1,reviews:[{reviewId:'test',stars:5,comment:'test',updatedAt:null,reply:null}],nextPageToken:null});
 assert.equal(reads,2);assert.equal(checks,2);
 assert.equal((await handler(req({account:'other'}))).status,400);
 assert.equal((await handler(req({pageToken:'x'.repeat(2049)}))).status,400);
});
