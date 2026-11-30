// REVIEW ONLY: owner import authorization for the currently registered
// Windows authority. No deployment entrypoint or credential export.
// Supabase's authenticated RPC verifies the JWT; never decode it as proof.
import {createSharedWindowsConfigHandler,createPgConfigStorage,createPgGoogleConfigStorage} from './shared-windows-config.mjs';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function createOwnerImportHandler({projectUrl,publishableKey,sql,cipher,provider,createClient,enabled=false,fetchImpl=fetch,restrictedRuntime=false}){
 const url=new URL(projectUrl);
 if(url.protocol!=='https:'||url.username||url.password||url.search||url.hash||url.pathname!=='/'||!url.hostname.endsWith('.supabase.co'))throw Error('invalid_origin');
 if(!['trendyol','google-business'].includes(provider))throw Error('invalid_provider');
 const storageFor=provider==='trendyol'?createPgConfigStorage:createPgGoogleConfigStorage;
 return async req=>{
  if(!enabled)return new Response(JSON.stringify({version:1,status:'disabled'}),{status:503,headers:{'Content-Type':'application/json','Cache-Control':'no-store'}});
  const bearer=req.headers.get('Authorization')||'';
  const primary=req.headers.get('x-nohut-agent-token')||'';
  const secondary=req.headers.get('x-nohut-secondary-token')||'';
  const token=secondary||primary;
  const device=req.headers.get('x-nohut-device-id')||'';
  let verified=null;
  async function runtime(tx,s,action,rev=null,row=null){
   const rows=await tx`select nohut_private.integration_runtime_access(${token},${device}::uuid,${s.user_id}::uuid,${s.session_id}::uuid,${s.restaurant_id}::uuid,${s.permission_version}::bigint,${provider},${action},${rev}::bigint,${row?.iv??null},${row?.ciphertext??null}) as result`;
   return rows[0]?.result??null;
  }
  async function secondaryRead(tx,s){
   const rows=await tx`select nohut_private.integration_secondary_read(${token},${device}::uuid,${s.user_id}::uuid,${s.session_id}::uuid,${s.restaurant_id}::uuid,${s.permission_version}::bigint,${provider}) as result`;
   return rows[0]?.result??null;
  }
  async function guard(tx,s){
   if(secondary){await secondaryRead(tx,s);return true;}
   if(restrictedRuntime)return (await runtime(tx,s,'guard'))?.ok===true;
   const rows=await tx`select nohut_private.shared_integration_owner_guard(${token},${device}::uuid,${s.user_id}::uuid,${s.session_id}::uuid,${s.restaurant_id}::uuid,${s.permission_version}::bigint) as ok`;
   return rows[0]?.ok===true;
  }
  const authorize=async(_req,action)=>{
   verified=null;
   if(secondary&&(!restrictedRuntime||primary||action==='save'))return null;
   if(!/^Bearer [A-Za-z0-9_.-]{20,8192}$/.test(bearer)||!(/^[a-f0-9]{64}$/).test(token)||!uuid.test(device))return null;
   const res=await fetchImpl(new URL(secondary?'/rest/v1/rpc/nohut_shared_secondary_bind':'/rest/v1/rpc/nohut_shared_integration_bind',url),{
    method:'POST',redirect:'error',signal:AbortSignal.timeout(10000),
    headers:{apikey:publishableKey,Authorization:bearer,'Content-Type':'application/json'},
    body:JSON.stringify(secondary?{p_device_id:device,p_device_token:token}:{p_device_id:device,p_agent_token:token})});
   if(!res.ok)return null;
   const s=await res.json();
   if(s?.status!=='ok'||s.aal!=='aal2'||s.device_id!==device||
    ![s.user_id,s.session_id,s.restaurant_id].every(x=>typeof x==='string'&&uuid.test(x))||
    !Number.isSafeInteger(s.permission_version)||s.permission_version<1)return null;
   if(!await sql.begin(tx=>guard(tx,s)))return null;
   verified=s;
   return {restaurantId:s.restaurant_id,userId:s.user_id,client:'windows',trusted:true,owner:!secondary,aal:'aal2'};
  };
  const storage={
   read:tenant=>sql.begin(async tx=>{
    const s=verified;
    if(!s||s.restaurant_id.toLowerCase()!==tenant||!await guard(tx,s))throw Error('denied');
    return secondary?secondaryRead(tx,s):restrictedRuntime?runtime(tx,s,'read'):storageFor(tx).read(tenant);
   }),
   compareAndSet:(tenant,rev,row)=>sql.begin(async tx=>{
    if(secondary)throw Error('denied');
    const s=verified;
    if(!s||s.restaurant_id.toLowerCase()!==tenant||!await guard(tx,s))throw Error('denied');
    return restrictedRuntime?(await runtime(tx,s,'save',rev,row))?.saved===true:storageFor(tx).compareAndSet(tenant,rev,row);
   })
  };
  return createSharedWindowsConfigHandler({authorize,storage,cipher,provider,createClient,enabled:true})(req);
 };
}
