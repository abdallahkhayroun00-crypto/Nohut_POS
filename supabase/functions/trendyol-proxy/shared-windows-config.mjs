// Shared Windows configuration service. No scheduler, no credential export.
// Private server module; not mounted by index.ts until the trusted Windows
// authorization adapter and deployment storage have been reviewed.
import { loadProxyConfig } from './config.mjs';
const encoder = new TextEncoder();
const decoder = new TextDecoder();
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const fields = ['apiBase','supplierId','apiKey','apiSecret','executorUser','pinnedStoreId'];
const envNames = {
 apiBase:'NOHUT_TRENDYOL_API_BASE',supplierId:'NOHUT_TRENDYOL_SUPPLIER_ID',
 apiKey:'NOHUT_TRENDYOL_API_KEY',apiSecret:'NOHUT_TRENDYOL_API_SECRET',
 executorUser:'NOHUT_TRENDYOL_EXECUTOR_USER',pinnedStoreId:'NOHUT_TRENDYOL_STORE_ID'
};
function normalize(tenant, input) {
 if (!input || typeof input!=='object' || Array.isArray(input)
 || Object.keys(input).some(k=>!fields.includes(k))
 || fields.some(k=>input[k]!=null && (typeof input[k]!=='string'||input[k].length>512))) throw Error('invalid_config');
 const values = Object.fromEntries(fields.map(k=>[envNames[k],input[k]??'']));
 return loadProxyConfig(k=>k==='NOHUT_TRENDYOL_PROXY_ENABLED'?'true':k==='NOHUT_TRENDYOL_RESTAURANT_ID'?tenant:values[k]);
}
function aad(tenant,revision) { return encoder.encode('nohut-trendyol-config-v1:'+tenant+':'+revision); }
const hex = b=>Array.from(new Uint8Array(b),x=>x.toString(16).padStart(2,'0')).join('');
function unhex(s) {
 if(typeof s!=='string'||s.length%2||!/^[0-9a-f]+$/.test(s)||s.length>16384) throw Error('invalid_envelope');
 return Uint8Array.from(s.match(/../g),x=>parseInt(x,16));
}
// Key is supplied by server-only secret storage, never by a Windows client.
export async function createConfigCipher(rawKey, cryptoImpl=globalThis.crypto, provider='trendyol') {
 if(!['trendyol','google-business'].includes(provider)) throw Error('invalid_provider');
 const bind=(tenant,revision)=>provider==='trendyol'?aad(tenant,revision):encoder.encode('nohut-google-business-config-v1:'+tenant+':'+revision);
 if(!(rawKey instanceof Uint8Array)||rawKey.length!==32) throw Error('invalid_wrapping_key');
 const key=await cryptoImpl.subtle.importKey('raw',rawKey,{name:'AES-GCM'},false,['encrypt','decrypt']);
 return {
  async seal(tenant,revision,config) {
   const iv=cryptoImpl.getRandomValues(new Uint8Array(12));
   const payload=provider==='trendyol'?Object.fromEntries(fields.map(k=>[k,config[k]??null])):normalizeGoogleConfig(config);
   const encrypted=await cryptoImpl.subtle.encrypt({name:'AES-GCM',iv,additionalData:bind(tenant,revision)},key,encoder.encode(JSON.stringify(payload)));
   return {iv:hex(iv),ciphertext:hex(encrypted)};
  },
  async open(tenant,revision,envelope) {
   const iv=unhex(envelope.iv);
   if(iv.length!==12) throw Error('invalid_envelope');
   const plain=await cryptoImpl.subtle.decrypt({name:'AES-GCM',iv,additionalData:bind(tenant,revision)},key,unhex(envelope.ciphertext));
   const parsed=JSON.parse(decoder.decode(plain));
   return provider==='trendyol'?normalize(tenant,parsed):normalizeGoogleConfig(parsed);
  }
 };
}
function response(status,body) {
 return new Response(JSON.stringify({version:1,...body}),{status,headers:{'content-type':'application/json','cache-control':'no-store'}});
}
// ports.authorize must derive tenant/user/device/client from verified session,
// trusted Windows device proof, fresh permissions and owner MFA for save.
// It must never trust body identity. storage.compareAndSet is atomic.
// read is metadata only; verify is a user-triggered GET, never a periodic poll.
export function createSharedWindowsConfigHandler({authorize,storage,cipher,createClient,enabled=false,provider='trendyol'}) {
 return async req=>{
  if(!enabled||!['trendyol','google-business'].includes(provider)) return response(503,{status:'disabled'});
  if(req.method!=='POST') return response(405,{status:'method_not_allowed'});
  let body;
  try {
   const reader=req.body?.getReader();
   if(!reader) return response(400,{status:'invalid_request'});
   let bytes=0; const chunks=[];
   for(;;){const {done,value}=await reader.read();if(done)break;bytes+=value.byteLength;if(bytes>8192){await reader.cancel();return response(400,{status:'invalid_request'});}chunks.push(value);}
   const all=new Uint8Array(bytes);let offset=0;for(const chunk of chunks){all.set(chunk,offset);offset+=chunk.length;}
   body=JSON.parse(decoder.decode(all));
  }catch{return response(400,{status:'invalid_request'});}
  const allowed=body?.action==='save'?['version','action','expectedRevision','config']:body?.action==='review_page'?['version','action','pageToken']:['version','action'];
  if(!body||typeof body!=='object'||Array.isArray(body)||body.version!==1||!['save','status','verify',...(provider==='google-business'?['review_summary','review_page']:[])].includes(body.action)
   ||Object.keys(body).some(k=>!allowed.includes(k))) return response(400,{status:'invalid_request'});
  try {
   const actor=await authorize(req,body.action);
   if(!actor||actor.client!=='windows'||actor.trusted!==true||!uuid.test(actor.restaurantId)
    ||(body.action==='save'&&(actor.owner!==true||actor.aal!=='aal2'))) return response(403,{status:'denied'});
   const tenant=actor.restaurantId.toLowerCase();
   const existing=await storage.read(tenant);
   const rev=existing?.revision??0;
   if(body.action==='status') return response(200,{status:'ok',configured:!!existing,revision:rev});
   if(body.action==='save'){
    if(!Number.isSafeInteger(body.expectedRevision)||body.expectedRevision<0) return response(400,{status:'invalid_request'});
    if(body.expectedRevision!==rev) return response(409,{status:'conflict'});
    let config;
    try{config=provider==='trendyol'?normalize(tenant,body.config):normalizeGoogleConfig(body.config);}catch{return response(400,{status:'invalid_config'});}
    // Verify the store before persisting. No PUT and no order/customer reads.
    const verified=await createClient(config).getStores({page:0,size:50});
    if(!verified.ok||!verified.matched||!/^\d{1,30}$/.test(String(verified.matched.id)))return response(422,{status:'verification_failed'});
    if(provider==='trendyol')config.pinnedStoreId=String(verified.matched.id);
    else if(String(verified.matched.id)!==config.location)return response(422,{status:'verification_failed'});
    const next=rev+1;
    const envelope=await cipher.seal(tenant,next,config);
    // Authorize again before persistence after provider network wait.
    const fresh=await authorize(req,'save');
    if(!fresh||fresh.restaurantId.toLowerCase()!==tenant||fresh.userId!==actor.userId||fresh.client!=='windows'||fresh.trusted!==true||fresh.owner!==true||fresh.aal!=='aal2')return response(403,{status:'denied'});
    if(!await storage.compareAndSet(tenant,rev,{revision:next,...envelope}))return response(409,{status:'conflict'});
    return response(200,{status:'ok',configured:true,revision:next});
   }
   if(!existing)return response(404,{status:'not_configured'});
   const config=await cipher.open(tenant,rev,existing);
   if(body.action==='review_page'){
    if(body.pageToken!=null&&(typeof body.pageToken!=='string'||!body.pageToken.length||body.pageToken.length>2048))return response(400,{status:'invalid_request'});
    const page=await createClient(config).reviewPage(body.pageToken);
    if(!page||!Array.isArray(page.reviews)||page.reviews.length>20)return response(422,{status:'verification_failed'});
    const fresh=await authorize(req,'review_page');
    if(!fresh||fresh.restaurantId.toLowerCase()!==tenant||fresh.userId!==actor.userId||fresh.client!=='windows'||fresh.trusted!==true)return response(403,{status:'denied'});
    const current=await storage.read(tenant);
    if(!current||current.revision!==rev||current.iv!==existing.iv||current.ciphertext!==existing.ciphertext)return response(409,{status:'conflict'});
    // Explicit fields only; never persist provider data or return secrets.
    return response(200,{status:'ok',configured:true,revision:rev,reviews:page.reviews.map(r=>({reviewId:r.reviewId,stars:r.stars,comment:r.comment,updatedAt:r.updatedAt,reply:r.reply})),nextPageToken:page.nextPageToken??null});
   }
   if(body.action==='review_summary'){
    const summary=await createClient(config).reviewSummary();
    if(!summary||!Number.isSafeInteger(summary.totalReviewCount)||summary.totalReviewCount<0||
     (summary.totalReviewCount===0?summary.averageRating!==null:(!Number.isFinite(summary.averageRating)||summary.averageRating<1||summary.averageRating>5)))return response(422,{status:'verification_failed'});
    // Re-check authorization and configuration after provider network wait.
    const fresh=await authorize(req,'review_summary');
    if(!fresh||fresh.restaurantId.toLowerCase()!==tenant||fresh.userId!==actor.userId||fresh.client!=='windows'||fresh.trusted!==true)return response(403,{status:'denied'});
    const current=await storage.read(tenant);
    if(!current||current.revision!==rev||current.iv!==existing.iv||current.ciphertext!==existing.ciphertext)return response(409,{status:'conflict'});
    return response(200,{status:'ok',configured:true,revision:rev,totalReviewCount:summary.totalReviewCount,averageRating:summary.averageRating});
   }
   const verified=await createClient(config).getStores({page:0,size:50});
   if(!verified.ok||!verified.matched||String(verified.matched.id)!==(provider==='trendyol'?config.pinnedStoreId:config.location))return response(422,{status:'verification_failed'});
   // The provider round-trip is not an authorization or configuration lease.
   const fresh=await authorize(req,'verify');
   if(!fresh||fresh.restaurantId.toLowerCase()!==tenant||fresh.userId!==actor.userId||fresh.client!=='windows'||fresh.trusted!==true)return response(403,{status:'denied'});
   const current=await storage.read(tenant);
   if(!current||current.revision!==rev||current.iv!==existing.iv||current.ciphertext!==existing.ciphertext)return response(409,{status:'conflict'});
   return response(200,{status:'ok',configured:true,revision:rev,...(provider==='trendyol'?{workingStatus:['OPEN','CLOSED'].includes(verified.matched.workingStatus)?verified.matched.workingStatus:'UNKNOWN'}:{})});
  }catch{return response(503,{status:'unavailable'});}
 };
}

// Real PostgreSQL storage adapter, to be supplied a dedicated restricted
// server SQL connection. Never call with a browser/client connection.
export function createPgConfigStorage(sql) {
 return {
  async read(tenant) {
   const rows=await sql`select revision,iv,ciphertext from nohut_private.trendyol_shared_config where restaurant_id=${tenant}::uuid`;
   if(!rows.length)return null;
   const revision=Number(rows[0].revision);
   if(!Number.isSafeInteger(revision)||revision<1)throw Error('invalid_revision');
   return {revision,iv:rows[0].iv,ciphertext:rows[0].ciphertext};
  },
  async compareAndSet(tenant,expected,row) {
   if(!Number.isSafeInteger(expected)||expected<0||!Number.isSafeInteger(row.revision)||row.revision!==expected+1)throw Error('invalid_revision');
   const result=expected===0
    ?await sql`insert into nohut_private.trendyol_shared_config(restaurant_id,revision,iv,ciphertext)
      values(${tenant}::uuid,${row.revision},${row.iv},${row.ciphertext})
      on conflict(restaurant_id) do nothing returning revision`
    :await sql`update nohut_private.trendyol_shared_config set revision=${row.revision},
       iv=${row.iv},ciphertext=${row.ciphertext},updated_at=clock_timestamp()
       where restaurant_id=${tenant}::uuid and revision=${expected} returning revision`;
   return result.length===1;
  }
 };
}

// OAuth credential fields exactly match the existing Windows DPAPI record.
export function normalizeGoogleConfig(input) {
 const keys=['clientId','clientSecret','refresh','account','location'];
 if(!input||typeof input!=='object'||Array.isArray(input)||Object.keys(input).length!==keys.length||keys.some(k=>typeof input[k]!=='string'||input[k].length<1||input[k].length>4096)||!(/^[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$/).test(input.clientId)||!(/^\d{1,30}$/).test(input.account)||!(/^\d{1,30}$/).test(input.location))throw Error('invalid_config');
 return Object.fromEntries(keys.map(k=>[k,input[k]]));
}

export function createPgGoogleConfigStorage(sql) {
 return {
  async read(tenant) {
   const rows=await sql`select revision,iv,ciphertext from nohut_private.google_shared_config where restaurant_id=${tenant}::uuid`;
   if(!rows.length)return null;
   const revision=Number(rows[0].revision);
   if(!Number.isSafeInteger(revision)||revision<1)throw Error('invalid_revision');
   return {revision,iv:rows[0].iv,ciphertext:rows[0].ciphertext};
  },
  async compareAndSet(tenant,expected,row) {
   if(!Number.isSafeInteger(expected)||expected<0||!Number.isSafeInteger(row.revision)||row.revision!==expected+1)throw Error('invalid_revision');
   const result=expected===0
    ?await sql`insert into nohut_private.google_shared_config(restaurant_id,revision,iv,ciphertext)
      values(${tenant}::uuid,${row.revision},${row.iv},${row.ciphertext})
      on conflict(restaurant_id) do nothing returning revision`
    :await sql`update nohut_private.google_shared_config set revision=${row.revision},
       iv=${row.iv},ciphertext=${row.ciphertext},updated_at=clock_timestamp()
       where restaurant_id=${tenant}::uuid and revision=${expected} returning revision`;
   return result.length===1;
  }
 };
}

