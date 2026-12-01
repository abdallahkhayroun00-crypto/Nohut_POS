// Disabled unless explicitly configured. No default database credential fallback.
import postgres from 'npm:postgres@3.4.7';
import {createOwnerImportHandler} from '../trendyol-proxy/shared-owner-auth.mjs';
import {createConfigCipher} from '../trendyol-proxy/shared-windows-config.mjs';
import {createTgoClient} from '../trendyol-proxy/tgo-client.mjs';
import {createGoogleVerifier} from '../trendyol-proxy/google-config-verifier.mjs';
const unavailable=()=>new Response(JSON.stringify({version:1,status:'disabled'}),{status:503,headers:{'Content-Type':'application/json','Cache-Control':'no-store'}});
export function serveSharedIntegration(provider:'trendyol'|'google-business'){
 let handler:Promise<(req:Request)=>Promise<Response>>|null=null;
 async function initialize(){
    const db=Deno.env.get('NOHUT_SHARED_CONFIG_DB_URL')??'';
    const key=Deno.env.get('NOHUT_SHARED_CONFIG_WRAPPING_KEY')??'';
    const projectUrl=Deno.env.get('SUPABASE_URL')??'';
    const publishableKey=Deno.env.get('NOHUT_SHARED_CONFIG_PUBLISHABLE_KEY')??'';
    if(!db||!(/^[a-f0-9]{64}$/).test(key)||!publishableKey)throw Error('not_configured');
    const dbUri=new URL(db);
    const username=decodeURIComponent(dbUri.username);
    if(!/^nohut_integration_login(?:\.[a-z0-9]+)?$/.test(username)||!['postgres:','postgresql:'].includes(dbUri.protocol)||dbUri.search||dbUri.hash)throw Error('invalid_runtime');
    const cipher=await createConfigCipher(Uint8Array.from(key.match(/../g)!,s=>parseInt(s,16)),globalThis.crypto,provider);
    const sql=postgres(db,{ssl:{rejectUnauthorized:true},max:2,prepare:false,connect_timeout:10});
    return createOwnerImportHandler({projectUrl,publishableKey,sql,cipher,provider,createClient:provider==='trendyol'?createTgoClient:createGoogleVerifier,enabled:true,restrictedRuntime:true});
 }
 Deno.serve(async req=>{
  if(Deno.env.get('NOHUT_SHARED_CONFIG_ENABLED')!=='true')return unavailable();
  try{
   handler??=initialize();
   return await (await handler)(req);
  }catch{return unavailable();}
 });
}
