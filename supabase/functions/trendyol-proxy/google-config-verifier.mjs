// On-demand Google API reads only. No persistent review cache or token export.
import {normalizeGoogleConfig} from './shared-windows-config.mjs';
export function createGoogleVerifier(input,{fetchImpl=fetch}={}){
 const c=normalizeGoogleConfig(input);
 async function request(url,options){
  const r=await fetchImpl(url,{...options,redirect:'error',signal:AbortSignal.timeout(10000)});
  if(!r.ok)return null;
  const reader=r.body?.getReader();if(!reader)return null;
  let size=0;const chunks=[];
  for(;;){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>262144){await reader.cancel();return null;}chunks.push(value);}
  const data=new Uint8Array(size);let offset=0;for(const chunk of chunks){data.set(chunk,offset);offset+=chunk.length;}
  return JSON.parse(new TextDecoder().decode(data));
 }
 async function access(){
   const tokens=await request('https://oauth2.googleapis.com/token',{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:new URLSearchParams({client_id:c.clientId,client_secret:c.clientSecret,refresh_token:c.refresh,grant_type:'refresh_token'})});
   if(typeof tokens?.access_token!=='string'||!tokens.access_token)throw Error('authorization_failed');
   return tokens.access_token;
 }
 return {async getStores(){
  try{
   const token=await access();
   // Verify the selected account/location relationship; minimal fields only.
   const url=new URL('https://mybusinessbusinessinformation.googleapis.com/v1/accounts/'+c.account+'/locations');
   url.searchParams.set('readMask','name');url.searchParams.set('pageSize','100');
   for(let page=0;page<10;page++){
    const result=await request(url,{method:'GET',headers:{Authorization:'Bearer '+token}});
    if(!result)return {ok:false};
    if(result.locations?.some(l=>l.name==='locations/'+c.location))return {ok:true,matched:{id:c.location}};
    if(typeof result.nextPageToken!=='string'||!result.nextPageToken)return {ok:false};
    url.searchParams.set('pageToken',result.nextPageToken);
   }
   return {ok:false};
  }catch{return {ok:false};}
 },
 async reviewPage(pageToken){
  const token=await access();
  const url=new URL('https://mybusiness.googleapis.com/v4/accounts/'+c.account+'/locations/'+c.location+'/reviews');
  url.searchParams.set('pageSize','20');
  url.searchParams.set('orderBy','updateTime desc');
  if(pageToken!=null){
   if(typeof pageToken!=='string'||pageToken.length>2048||!pageToken.length)throw Error('invalid_page');
   url.searchParams.set('pageToken',pageToken);
  }
  const data=await request(url,{method:'GET',headers:{Authorization:'Bearer '+token}});
  if(!data||!Array.isArray(data.reviews??[])||(data.reviews??[]).length>20)throw Error('invalid_provider_response');
  const stars={ONE:1,TWO:2,THREE:3,FOUR:4,FIVE:5};
  const rows=(data.reviews??[]).map(r=>{
   if(typeof r.reviewId!=='string'||!r.reviewId.length||r.reviewId.length>512||!Object.hasOwn(stars,r.starRating))throw Error('invalid_review');
   // Do not relay profile URLs or reviewer names. Text is live and never stored.
   return {reviewId:r.reviewId,stars:stars[r.starRating],comment:typeof r.comment==='string'?r.comment.slice(0,8000):'',updatedAt:typeof r.updateTime==='string'?r.updateTime.slice(0,64):null,reply:typeof r.reviewReply?.comment==='string'?r.reviewReply.comment.slice(0,8000):null};
  });
  const next=data.nextPageToken??null;
  if(next!==null&&(typeof next!=='string'||!next.length||next.length>2048))throw Error('invalid_page');
  return {reviews:rows,nextPageToken:next};
 },
 async reviewSummary(){
  const token=await access();
  const url=new URL('https://mybusiness.googleapis.com/v4/accounts/'+c.account+'/locations/'+c.location+'/reviews');
  url.searchParams.set('pageSize','1');
  const data=await request(url,{method:'GET',headers:{Authorization:'Bearer '+token}});
  if(!data||!Number.isSafeInteger(data.totalReviewCount)||data.totalReviewCount<0||
     (data.totalReviewCount>0&&(!Number.isFinite(data.averageRating)||data.averageRating<1||data.averageRating>5)))throw Error('invalid_provider_response');
  // No individual review, reviewer identity, comment, or token is returned.
  return {totalReviewCount:data.totalReviewCount,averageRating:data.totalReviewCount===0?null:data.averageRating};
 }
 };
}
