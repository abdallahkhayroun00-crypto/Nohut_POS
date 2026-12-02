import { describe, expect, it } from 'vitest';
import { OwnerPinBroker, type OwnerPinBrokerPorts, type ProviderOwnerSession } from '../functions/_lib/owner-pin-broker';
import { ownerPinCandidate } from '../functions/_lib/owner-pin-candidate';
const ownerId = 'f1000000-0000-4000-8000-000000000002';
const deviceId = 'f1000000-0000-4000-8000-000000000004';
const sessionId = 'f1000000-0000-4000-8000-000000000005';
const ticketId = 'f1000000-0000-4000-8000-000000000006';
const identity = { ownerId, username:'owner1', localUsername:'Öwner1',
  email:'owner@example.invalid', pepperHex:'00112233445566778899aabbccddeeff102132435465768798a9bacbdcedfe0f' };
const input = {username:'Öwner1',pin:'58291',deviceId,client:'yonetici'};
function fixture() {
  const calls: string[] = [];
  let allow = true, finish = 'enrolled', valid = true;
  let issued: ProviderOwnerSession = {accessToken:'synthetic-access',refreshToken:'synthetic-refresh',
    expiresIn:3600,userId:ownerId,sessionId,aal:'aal1'};
  const ports: OwnerPinBrokerPorts = {
    async begin(o,d,c) {
      calls.push('begin'); expect(o).toBe(ownerId); expect(d).toBe(deviceId);
      expect(c).toBe(await ownerPinCandidate(ownerId,input.pin,identity.pepperHex));
      return allow ? ticketId : null;
    },
    async issueExistingOwnerSession(o,e) {
      calls.push('issue'); expect(o).toBe(ownerId); expect(e).toBe(identity.email); return issued;
    },
    async finish(t,o,d,s,p) {
      calls.push('finish'); expect([t,o,d,s,p]).toEqual([ticketId,ownerId,deviceId,sessionId,input.pin]);
      return finish;
    },
    async whoami(a,d) {
      calls.push('whoami'); expect([a,d]).toEqual([issued.accessToken,deviceId]);
      return {status:'ok',username:'owner1',is_owner:valid,has_pin:true,mfa:false};
    },
    async revokeSession(a,d) { calls.push('revoke'); expect([a,d]).toEqual([issued.accessToken,deviceId]); },
  };
  return {calls,ports,deny:()=>{allow=false},rejectFinish:()=>{finish='refused'},badWho:()=>{valid=false},
    wrongUser:()=>{issued={...issued,userId:'f1000000-0000-4000-8000-000000000099'}}};
}
describe('owner PIN enrollment broker, review-only',()=>{
  it('orders durable PIN verification, genuine session, device registration and final identity check',async()=>{
    const f=fixture();
    const result=await new OwnerPinBroker(identity,f.ports).enroll(input);
    expect(result.ok).toBe(true);
    expect(f.calls).toEqual(['begin','issue','finish','whoami']);
    if(result.ok) expect(result.session.aal).toBe('aal1');
  });
  it('never issues provider credentials after wrong PIN or disallowed client',async()=>{
    const f=fixture(); f.deny();
    const b=new OwnerPinBroker(identity,f.ports);
    expect((await b.enroll(input)).ok).toBe(false);
    expect((await b.enroll({...input,client:'personel'})).ok).toBe(false);
    expect(f.calls).toEqual(['begin']);
  });
  it('revokes wrong provider subject, failed ticket and failed final role check',async()=>{
    for(const failure of ['wrongUser','rejectFinish','badWho'] as const){
      const f=fixture(); f[failure]();
      expect((await new OwnerPinBroker(identity,f.ports).enroll(input)).ok).toBe(false);
      expect(f.calls.at(-1)).toBe('revoke');
      if(failure==='wrongUser') expect(f.calls).not.toContain('finish');
      if(failure==='rejectFinish') expect(f.calls).not.toContain('whoami');
    }
  });
});
