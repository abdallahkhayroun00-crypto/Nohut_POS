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
