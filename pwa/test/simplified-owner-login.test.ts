// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { signIn, type AppDef } from '../src/shared/runtime';
import { SessionClient } from '../src/shared/session';
const app: AppDef = {name:'Synthetic',client:'yonetici',home:'dashboard',nav:()=>[],navOf:()=> 'dashboard',screen:()=>null};
const cap = {ownerPinLogin:true,ownerPinRecovery:false};
const field = (root:HTMLElement,name:string) => root.querySelector<HTMLInputElement>('input[name="'+name+'"]');
const submit = (root:HTMLElement) => root.querySelector('form')!.dispatchEvent(new Event('submit',{cancelable:true}));
function stub(error?:string) {
  const calls: {url:string;body:any}[]=[];
  const fetcher=(async(url:string,init?:RequestInit)=>{
    calls.push({url,body:JSON.parse(String(init?.body))});
    return new Response(JSON.stringify(error?{error}:{session:{status:'ok',username:'synthetic',is_owner:true,has_pin:true,mfa:false},accessToken:'synthetic-access'}),{status:error?401:200});
  }) as unknown as typeof fetch;
  return {calls,client:new SessionClient('yonetici',fetcher)};
}
describe('server-gated simplified owner login',()=>{
  beforeEach(()=>localStorage.clear());
  it('first login shows only username and PIN; no owner verification tab',async()=>{
    const s=stub(),on=vi.fn(),root=signIn(app,'reachable',s.client,on,cap);
    expect(root.textContent).toContain('İlk Aktivasyon');
    expect(root.textContent).not.toContain('Sahip Doğrulama');
    expect(field(root,'password')).toBeNull();
    expect(field(root,'code')).toBeNull();
    expect(field(root,'pin')!.maxLength).toBe(5);
    field(root,'username')!.value='synthetic';
    field(root,'pin')!.value='58291';submit(root);
    await vi.waitFor(()=>expect(on).toHaveBeenCalledTimes(1));
    expect(s.calls[0]!.url).toBe('/api/auth/login');
    expect(s.calls[0]!.body).toMatchObject({username:'synthetic',pin:'58291',client:'yonetici'});
    expect(field(root,'pin')!.value).toBe('');
  });
  it('remembered device asks PIN only',async()=>{
    localStorage.setItem('nohut.hasSession','1');
    const s=stub(),on=vi.fn(),root=signIn(app,'reachable',s.client,on,cap);
    expect(field(root,'username')).toBeNull();
    field(root,'pin')!.value='58291';submit(root);
    await vi.waitFor(()=>expect(on).toHaveBeenCalledTimes(1));
    expect(s.calls[0]!.url).toBe('/api/auth/unlock');
    expect(field(root,'pin')!.value).toBe('');
  });
  it('does not silently expose the old TOTP form or authenticate on setup failure',async()=>{
    const s=stub('owner_setup_required'),on=vi.fn(),root=signIn(app,'reachable',s.client,on,cap);
    field(root,'username')!.value='synthetic';field(root,'pin')!.value='58291';submit(root);
    await vi.waitFor(()=>expect(root.textContent).toContain('Hesap PIN girişi henüz hazır değil'));
    expect(on).not.toHaveBeenCalled();
    expect(field(root,'password')).toBeNull();
    expect(field(root,'pin')!.value).toBe('');
    expect(signIn(app,'reachable',s.client,on).textContent).toContain('Sahip Doğrulama');
  });
});

describe('TOTP recovery presentation (synthetic server contract)',()=>{
  beforeEach(()=>localStorage.clear());
  it('shows recovery only when server advertises it, resets without signing in',async()=>{
    const calls: {url:string;body:any}[]=[];
    const fake=(async(url:string,init?:RequestInit)=>{
      calls.push({url,body:JSON.parse(String(init?.body))});
      return new Response(JSON.stringify({status:'recovered'}));
    }) as unknown as typeof fetch;
    const client=new SessionClient('yonetici',fake),on=vi.fn();
    localStorage.setItem('nohut.hasSession','1');
    const root=signIn(app,'reachable',client,on,{ownerPinLogin:true,ownerPinRecovery:true});
    const find=()=>Array.from(root.querySelectorAll('button')).find(b=>b.textContent==='PIN Değiştir / PIN’imi Unuttum');
    expect(find()).toBeDefined();
    find()!.click();
    expect(field(root,'password')).toBeNull();
    field(root,'username')!.value='synthetic';field(root,'code')!.value='123456';
    field(root,'pin')!.value='58291';field(root,'repeatPin')!.value='83924';
    submit(root);expect(calls).toHaveLength(0);
    field(root,'repeatPin')!.value='58291';submit(root);
    await vi.waitFor(()=>expect(root.textContent).toContain('PIN değiştirildi'));
    expect(calls).toHaveLength(1);
    expect(calls[0]!.url).toBe('/api/auth/owner-recover');
    expect(calls[0]!.body).toMatchObject({username:'synthetic',code:'123456',pin:'58291',client:'yonetici'});
    expect(calls[0]!.body.password).toBeUndefined();
    expect(on).not.toHaveBeenCalled();
    expect(localStorage.getItem('nohut.hasSession')).toBeNull();
    expect(field(root,'code')).toBeNull();
  });
  it('does not expose recovery form when capability is disabled',()=>{
    const s=stub(),root=signIn(app,'reachable',s.client,vi.fn(),cap);
    expect(root.textContent).toContain('PIN kurtarma henüz etkin değil');
    expect(field(root,'code')).toBeNull();
  });
});
