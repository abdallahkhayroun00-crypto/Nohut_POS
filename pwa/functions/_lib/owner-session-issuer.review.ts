// REVIEW ONLY #111. Server-side provider bridge, NOT a public route.
// A trusted caller must first consume the durable PIN-attempt budget and
// obtain a device-bound ticket. No service credential belongs in browser src.
import type { ProviderOwnerSession } from './owner-pin-broker';
import type { Fetcher } from './bff';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
type Config = { base: string; publicKey: string; serviceKey: string; ownerId: string; ownerEmail: string };
function claims(token: string): Record<string, unknown> {
  const segments = token.split('.');
  if (segments.length !== 3) throw new Error('invalid_provider_session');
  const b64 = segments[1]!.replace(/-/g,'+').replace(/_/g,'/');
  return JSON.parse(atob(b64.padEnd(Math.ceil(b64.length/4)*4,'=')));
}
export class ReviewOwnerSessionIssuer {
  constructor(private readonly config: Config, private readonly send: Fetcher = fetch) {}
  private async call(path: string, key: string, token: string, method: string, body?: unknown): Promise<any> {
    const response = await this.send(this.config.base+path,{
      method, redirect:'error',
      headers:{apikey:key,Authorization:'Bearer '+token,'Content-Type':'application/json'},
      ...(body===undefined?{}:{body:JSON.stringify(body)}),
    });
    if(!response.ok) throw new Error('provider_unavailable');
    return response.status===204 ? null : await response.json();
  }
  async issueExistingOwnerSession(ownerId:string,email:string): Promise<ProviderOwnerSession> {
    const c=this.config;
    if(!/^https:\/\/[a-z0-9-]+\.supabase\.co$/.test(c.base) ||
       !UUID.test(ownerId) || ownerId!==c.ownerId || email!==c.ownerEmail ||
       !email.includes('@') || c.serviceKey.length<20 || c.publicKey.length<20 ||
       c.serviceKey===c.publicKey) throw new Error('invalid_owner_configuration');
    // Preflight the configured EXISTING identity. Never take an arbitrary
    // address from a browser. generate_link is the provider's admin API.
    const user=await this.call('/auth/v1/admin/users/'+ownerId,c.serviceKey,c.serviceKey,'GET');
    if(user?.id!==ownerId || user?.email!==email || !user?.email_confirmed_at)
      throw new Error('owner_identity_mismatch');
    const link=await this.call('/auth/v1/admin/generate_link',c.serviceKey,c.serviceKey,'POST',
      {type:'magiclink',email});
    if(link?.id!==ownerId || typeof link?.hashed_token!=='string' || !link.hashed_token ||
       !['magiclink','email'].includes(link.verification_type))
      throw new Error('owner_identity_mismatch');
    // Exchange server-side only. Never return the link/hash to the caller.
    const issued=await this.call('/auth/v1/verify',c.publicKey,c.publicKey,'POST',
      {type:'email',token_hash:link.hashed_token});
    const access=issued?.access_token;
    try {
      if(typeof access!=='string' || typeof issued?.refresh_token!=='string' ||
         !issued.refresh_token || issued?.user?.id!==ownerId ||
         typeof issued?.expires_in!=='number' || issued.expires_in<=0)
        throw new Error('invalid_provider_session');
      // Do not trust decoded JWT claims alone; validate the token with Auth.
      const verified=await this.call('/auth/v1/user',c.publicKey,access,'GET');
      const jwt=claims(access);
      if(verified?.id!==ownerId || verified?.email!==email || jwt.sub!==ownerId ||
         jwt.aal!=='aal1' || jwt.role!=='authenticated' ||
         typeof jwt.session_id!=='string' || !UUID.test(jwt.session_id) ||
         typeof jwt.exp!=='number' || jwt.exp<=Math.floor(Date.now()/1000))
        throw new Error('invalid_provider_session');
      return {accessToken:access,refreshToken:issued.refresh_token,expiresIn:issued.expires_in,
        userId:ownerId,sessionId:jwt.session_id,aal:'aal1'};
    } catch {
      if(typeof access==='string' && access) {
        try { await this.call('/auth/v1/logout?scope=local',c.publicKey,access,'POST',{}); } catch { /* fail closed */ }
      }
      throw new Error('invalid_provider_session');
    }
  }
}
