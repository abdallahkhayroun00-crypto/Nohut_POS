import { describe,expect,it } from 'vitest';
import { OwnerPinBroker } from '../functions/_lib/owner-pin-broker';
import { LoginBff, Throttle } from '../functions/_lib/bff';
import { ReviewOwnerSessionIssuer } from '../functions/_lib/owner-session-issuer.review';

const ownerId='f1000000-0000-4000-8000-000000000002';
const deviceId='f1000000-0000-4000-8000-000000000004';
const sessionId='f1000000-0000-4000-8000-000000000005';
const ticketId='f1000000-0000-4000-8000-000000000006';
const config={base:'https://synthetic.supabase.co',publicKey:'synthetic-publishable-key',serviceKey:'synthetic-server-role-key',ownerId,ownerEmail:'owner@example.invalid'};
const identity={ownerId,username:'owner1',email:config.ownerEmail,pepperHex:'00112233445566778899aabbccddeeff102132435465768798a9bacbdcedfe0f'};
const input={username:'owner1',pin:'58291',deviceId,client:'yonetici'};
function fixture(failure?: 'pin'|'admin'|'jwt'|'finish'|'whoami'|'provenance') {
  const calls:string[]=[];
  const ok=(x:unknown)=>new Response(JSON.stringify(x),{status:200});
  const jwt='synthetic.'+btoa(JSON.stringify({sub:ownerId,role:'authenticated',aal:failure==='jwt'?'aal2':'aal1',session_id:sessionId,exp:Math.floor(Date.now()/1000)+3600})).replace(/=/g,'')+'.synthetic';
  const user={id:ownerId,email:config.ownerEmail,email_confirmed_at:'2026-01-01T00:00:00Z'};
  const send=async(url:string,init?:RequestInit)=>{
    const path=url.replace(config.base,'');
    calls.push(path);
    const h=new Headers(init?.headers);
    const body=init?.body?JSON.parse(String(init.body)):{};
    if(path.startsWith('/auth/v1/admin/')||path.includes('/nohut_begin_owner_pin_enrollment')||path.includes('/nohut_finish_owner_pin_enrollment')){
      expect(h.get('apikey')).toBe(config.serviceKey);
    }else expect(h.get('apikey')).toBe(config.publicKey);
    if(path.endsWith('/nohut_begin_owner_pin_enrollment')) return ok(failure==='pin'?null:ticketId);
    if(path.endsWith('/admin/users/'+ownerId)) return ok(failure==='admin'?{...user,id:deviceId}:user);
    if(path.endsWith('/admin/generate_link')){
      expect(body).toEqual({type:'magiclink',email:config.ownerEmail});
      return ok({...user,hashed_token:'synthetic-one-time-hash',verification_type:'magiclink'});
    }
    if(path.endsWith('/auth/v1/verify')){
      expect(body).toEqual({type:'email',token_hash:'synthetic-one-time-hash'});
      return ok({access_token:jwt,refresh_token:'synthetic-refresh',expires_in:3600,user});
    }
    if(path.endsWith('/auth/v1/user')) return ok(user);
    if(path.endsWith('/auth/v1/token?grant_type=refresh_token')) return ok({access_token:jwt,refresh_token:'synthetic-rotated',expires_in:3600});
    if(path.endsWith('/nohut_verify_pin')) return ok(body.p_pin==='58291'?'ok':'wrong');
    if(path.endsWith('/nohut_finish_owner_pin_enrollment')){
      expect(body.p_session_id).toBe(sessionId);
      return ok(failure==='finish'?'refused':'enrolled');
    }
    if(path.endsWith('/nohut_whoami')) return ok({status:'ok',username:'owner1',is_owner:failure!=='whoami',has_pin:true,mfa:false});
    if(path.endsWith('/nohut_owner_pin_session_status')) return ok(failure==='provenance'?'refused':'pin_session');
    if(path.endsWith('/nohut_logout')||path.endsWith('/logout?scope=local')) return new Response(null,{status:204});
    throw Error('unexpected synthetic path');
  };
  return {calls,send,broker:new OwnerPinBroker(identity,new ReviewOwnerSessionIssuer(config,send))};
}
describe('review provider session bridge',()=>{
  it('only exchanges a server-generated one-use link after PIN proof and returns authentic provider AAL1',async()=>{
    const f=fixture();
    const r=await f.broker.enroll(input);
    expect(r.ok).toBe(true);
    if(r.ok){expect(r.session.aal).toBe('aal1');expect(r.session.sessionId).toBe(sessionId);}
    expect(f.calls).toEqual(['/rest/v1/rpc/nohut_begin_owner_pin_enrollment','/auth/v1/admin/users/'+ownerId,'/auth/v1/admin/generate_link','/auth/v1/verify','/auth/v1/user','/rest/v1/rpc/nohut_finish_owner_pin_enrollment','/rest/v1/rpc/nohut_whoami','/rest/v1/rpc/nohut_owner_pin_session_status']);
  });
  it('refuses PIN and preflight identity mismatch before provider token exchange',async()=>{
    for(const failure of ['pin','admin'] as const){
      const f=fixture(failure);
      expect((await f.broker.enroll(input)).ok).toBe(false);
      expect(f.calls).not.toContain('/auth/v1/admin/generate_link');
      expect(f.calls).not.toContain('/auth/v1/verify');
    }
  });
  it('revokes the specific provider session when validation or registration fails',async()=>{
    for(const failure of ['jwt','finish','whoami','provenance'] as const){
      const f=fixture(failure);
      expect((await f.broker.enroll(input)).ok).toBe(false);
      expect(f.calls.at(-1)).toBe('/auth/v1/logout?scope=local');
    }
  });
});

describe('review-only first and returning PWA login',()=>{
  const origin='https://synthetic.pages.dev';
  const env={SUPABASE_URL:config.base,SUPABASE_PUBLISHABLE_KEY:config.publicKey,
    NOHUT_OWNER_USERNAME:identity.username,NOHUT_OWNER_EMAIL:config.ownerEmail,NOHUT_OWNER_USER_ID:ownerId};
  const req=(path:string,body:Record<string,unknown>,cookie?:string)=>new Request(origin+'/api/auth/'+path,{
    method:'POST',headers:{Origin:origin,'Content-Type':'application/json',...(cookie?{Cookie:cookie}:{})},body:JSON.stringify(body),
  });
  it('normal login enrolls a new device, then PIN-only unlocks the same session',async()=>{
    const f=fixture();
    const bff=new LoginBff(env,f.send,new Throttle(),f.broker);
    const first=await bff.handle(req('login',input),'login');
    expect(first.status).toBe(200);
    const initial=await first.json() as any;
    expect(initial.session.mfa).toBe(false);
    expect(initial.session.is_owner).toBe(true);
    expect(initial.refreshToken).toBeUndefined();
    expect(first.headers.get('Set-Cookie')).toContain('HttpOnly');
    const cookie=first.headers.get('Set-Cookie')!.split(';')[0];
    const next=await bff.handle(req('unlock',{deviceId,client:'yonetici',pin:'58291'},cookie),'unlock');
    expect(next.status).toBe(200);
    expect((await next.json() as any).session.is_owner).toBe(true);
    expect(f.calls.filter(x=>x.endsWith('/admin/generate_link'))).toHaveLength(1);
  });
  it('does not advertise incomplete login/recovery capability even with an injected review broker',async()=>{
    const f=fixture();
    const bff=new LoginBff(env,f.send,new Throttle(),f.broker);
    const response=await bff.handle(req('capabilities',{deviceId,client:'yonetici'}),'capabilities');
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ownerPinLogin:false,ownerPinRecovery:false});
    expect(f.calls).toEqual([]);
  });
  it('production constructor without reviewed broker retains legacy setup requirement',async()=>{
    const f=fixture();
    const result=await new LoginBff(env,f.send).handle(req('login',input),'login');
    expect(result.status).toBe(401);
    expect((await result.json() as any).error).toBe('owner_setup_required');
    expect(f.calls).toEqual([]);
  });
  it('no PIN session provenance means no token or cookie on new-device login',async()=>{
    const f=fixture('provenance');
    const result=await new LoginBff(env,f.send,new Throttle(),f.broker).handle(req('login',input),'login');
    expect(result.status).toBe(503);
    expect(result.headers.get('Set-Cookie')).toBeNull();
    expect((await result.json() as any).accessToken).toBeUndefined();
  });
});
