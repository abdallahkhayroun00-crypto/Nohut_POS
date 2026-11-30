// Server-only verification. No polling, review download, write or token export.
import {normalizeGoogleConfig} from './shared-windows-config.mjs';
export function createGoogleVerifier(input,{fetchImpl=fetch}={}){
 const c=normalizeGoogleConfig(input);
 async function request(url,options){
  const r=await fetchImpl(url,{...options,redirect:'error',signal:AbortSignal.timeout(10000)});
  if(!r.ok)return null;
  const reader=r.body?.getReader();if(!reader)return null;
  let size=0;const chunks=[];
  for(;;){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>65536){await reader.cancel();return null;}chunks.push(value);}
  const data=new Uint8Array(size);let offset=0;for(const chunk of chunks){data.set(chunk,offset);offset+=chunk.length;}
  return JSON.parse(new TextDecoder().decode(data));
 }
 return {async getStores(){
  try{
   const tokens=await request('https://oauth2.googleapis.com/token',{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:new URLSearchParams({client_id:c.clientId,client_secret:c.clientSecret,refresh_token:c.refresh,grant_type:'refresh_token'})});
   if(typeof tokens?.access_token!=='string'||!tokens.access_token)return {ok:false};
   // Verify the selected account/location relationship; minimal fields only.
   const url=new URL('https://mybusinessbusinessinformation.googleapis.com/v1/accounts/'+c.account+'/locations');
   url.searchParams.set('readMask','name');url.searchParams.set('pageSize','100');
   for(let page=0;page<10;page++){
    const result=await request(url,{method:'GET',headers:{Authorization:'Bearer '+tokens.access_token}});
    if(!result)return {ok:false};
    if(result.locations?.some(l=>l.name==='locations/'+c.location))return {ok:true,matched:{id:c.location}};
    if(typeof result.nextPageToken!=='string'||!result.nextPageToken)return {ok:false};
    url.searchParams.set('pageToken',result.nextPageToken);
   }
   return {ok:false};
  }catch{return {ok:false};}
 }};
}
