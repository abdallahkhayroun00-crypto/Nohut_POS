// Login BFF (3B-2) against a synthetic Supabase stand-in: no network.
import { describe, expect, it } from 'vitest';
import { COOKIE, LoginBff, Throttle, pinPassword, readCookie } from '../functions/_lib/bff';

const ORIGIN = 'https://nohut-personel.pages.dev';
const DEV = '2b1c9e0a-5d0f-4a4e-9b51-3f2d6a7c8e90';
/** What the provider stores as `deniz`'s password: derived from PIN 58291, never typed. */
const DENIZ_PASSWORD = await pinPassword('58291', 'deniz');
const env = { SUPABASE_URL: 'https://synthetic-test.supabase.co', SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_synthetic_000000' };

/** Synthetic Supabase: one user `deniz`, PIN 58291 (password derived from it). */
function fakeSupabase() {
  const calls: string[] = [];
  let n = 0, pin: string | null = null, pinFailed = 0, passwordChanged: string | null = null;
  const live = new Set<string>();
  const fresh = new Set<string>(); // access tokens that carry a recent password amr
  const tokens = (pw = false) => {
    n++;
    const t = { access_token: `access-token-synthetic-${n}`, refresh_token: `refresh-synthetic-${n}`, expires_in: 3600 };
    live.add(t.refresh_token);
    if (pw) fresh.add(t.access_token);
    return t;
  };
  const ok = (b: unknown) => new Response(JSON.stringify(b), { status: 200 });
  const fetcher = async (url: string, init?: RequestInit) => {
    const path = url.replace(env.SUPABASE_URL, '');
    calls.push(path);
    const body = init?.body ? JSON.parse(String(init.body)) : {};
    const bearer = String((init?.headers as Record<string, string>)?.Authorization ?? '').replace('Bearer ', '');
    if (path === '/auth/v1/token?grant_type=password') {
      return body.email === 'deniz@users.nohut.invalid' && body.password === DENIZ_PASSWORD
        ? ok(tokens(true)) : new Response('{"error":"invalid_grant"}', { status: 400 });
    }
    if (path === '/auth/v1/token?grant_type=refresh_token') {
      if (!live.delete(body.refresh_token)) return new Response('{}', { status: 400 });
      return ok(tokens());
    }
    if (path === '/auth/v1/signup') {
      if (body.email === 'yeni@users.nohut.invalid') return ok(tokens(true));
      return new Response('{"msg":"User already registered"}', { status: 422 });
    }
    if (path === '/rest/v1/rpc/nohut_activate_account') {
      if (body.p_code === 'K7M2P9' && body.p_pin === '58291') { pin = body.p_pin; return ok({ status: 'activated', pos_employee_id: 12 }); }
      return ok({ status: body.p_code === 'LOCKED9' ? 'too_many_attempts' : 'invalid_activation' });
    }
    if (path === '/auth/v1/logout?scope=local') return new Response(null, { status: 204 });
    if (path === '/auth/v1/user' && init?.method === 'PUT') { passwordChanged = body.password; return ok({}); }
    if (path === '/auth/v1/user') return ok({ factors: [{ id: 'factor-1', factor_type: 'totp', status: 'verified' }] });
    if (path === '/auth/v1/factors/factor-1/challenge') return ok({ id: 'challenge-1' });
    if (path === '/auth/v1/factors/factor-1/verify') return body.code === '123456' ? ok(tokens()) : new Response('{}', { status: 422 });
    if (path === '/rest/v1/rpc/nohut_register_device' || path === '/rest/v1/rpc/nohut_logout') return new Response(null, { status: 204 });
    if (path === '/rest/v1/rpc/nohut_whoami') return ok({ status: 'ok', username: 'deniz', role: 'Personel', has_pin: pin != null, grants: ['orders.create'] });
    if (path === '/rest/v1/rpc/nohut_set_pin') {
      if (!fresh.has(bearer)) return new Response('{"message":"password_required"}', { status: 403 });
      pin = body.p_pin; return new Response(null, { status: 204 });
    }
    if (path === '/rest/v1/rpc/nohut_verify_pin') {
      if (pin == null) return ok('no_pin');
      if (body.p_pin === pin) { pinFailed = 0; return ok('ok'); }
      if (++pinFailed >= 5) { pin = null; pinFailed = 0; return ok('locked'); }
      return ok('wrong');
    }
    return new Response('{}', { status: 404 });
  };
  return { fetcher, calls, passwordChanged: () => passwordChanged };
}

function req(action: string, body: Record<string, unknown>, opts: { cookie?: string; bearer?: string; origin?: string } = {}) {
  const headers: Record<string, string> = { 'Content-Type': 'application/json', Origin: opts.origin ?? ORIGIN, 'CF-Connecting-IP': '203.0.113.7' };
  if (opts.cookie) headers.Cookie = opts.cookie;
  if (opts.bearer) headers.Authorization = `Bearer ${opts.bearer}`;
  return new Request(`${ORIGIN}/api/auth/${action}`, { method: 'POST', headers, body: JSON.stringify({ deviceId: DEV, client: 'personel', ...body }) });
}
const cookieOf = (r: Response) => (r.headers.get('Set-Cookie') ?? '').split(';')[0] ?? '';

describe('Existing owner identity bridge', () => {
  const ownerId = '30000000-0000-4000-8000-000000000003';
  const ownerEnv = {...env, NOHUT_OWNER_USERNAME: 'owner1',
    NOHUT_OWNER_LOCAL_USERNAME: 'Öwner1', NOHUT_OWNER_EMAIL: 'owner@example.test',
    NOHUT_OWNER_USER_ID: ownerId};
  function ownerFixture({wrongUuid = false, owner = true, mfa = true} = {}) {
    const calls: string[] = [];
    const passwords: string[] = [];
    let pinSet = false;
    let actualPin = '';
    const ok = (b: unknown) => new Response(JSON.stringify(b), {status:200});
    const fetcher = async (url: string, init?: RequestInit) => {
      const path = url.replace(env.SUPABASE_URL, '');
      calls.push(path);
      const body = init?.body ? JSON.parse(String(init.body)) : {};
      if (path === '/auth/v1/token?grant_type=password') {
        passwords.push(body.password);
        return body.email === 'owner@example.test' && body.password === 'synthetic-strong-owner-password'
          ? ok({access_token:'owner-access-before-mfa',refresh_token:'owner-refresh-before-mfa'})
          : new Response('{}',{status:400});
      }
      if(path === '/auth/v1/user') return ok({id: wrongUuid ? DEV : ownerId,
        factors: mfa ? [{id:'factor-1',factor_type:'totp',status:'verified'}] : []});
      if(path === '/auth/v1/factors/factor-1/challenge') return ok({id:'challenge'});
      if(path === '/auth/v1/factors/factor-1/verify') return body.code === '123456'
        ? ok({access_token:'owner-access-after-mfa',refresh_token:'owner-refresh-after-mfa'})
        : new Response('{}',{status:400});
      if(path === '/rest/v1/rpc/nohut_register_device') return new Response(null,{status:204});
      if(path === '/rest/v1/rpc/nohut_set_pin') {
        actualPin = body.p_pin; pinSet = /^[0-9]{5}$/.test(actualPin); return new Response(null,{status:204});
      }
      if(path === '/rest/v1/rpc/nohut_whoami') return ok({status:'ok',username:'owner1',
        role:'Yönetici',is_owner:owner,mfa:true,has_pin:pinSet,employee_id:12});
      if(path === '/auth/v1/token?grant_type=refresh_token') return ok({
        access_token:'owner-access-after-unlock',refresh_token:'owner-refresh-after-unlock'});
      if(path === '/rest/v1/rpc/nohut_verify_pin') return ok(body.p_pin === actualPin ? 'ok' : 'wrong');
      if(path === '/auth/v1/logout' || path === '/auth/v1/logout?scope=local' || path === '/rest/v1/rpc/nohut_logout') return new Response(null,{status:204});
      return new Response('{}',{status:404});
    };
    return {fetcher,calls,passwords};
  }
  const input = {client:'yonetici',username:'Öwner1',password:'synthetic-strong-owner-password',
    code:'123456',pin:'58291'};
  it('maps only the explicit local alias to the same existing owner, then unlocks with PIN', async () => {
    const s = ownerFixture();
    const bff = new LoginBff(ownerEnv,s.fetcher);
    const r = await bff.handle(req('owner-login',input),'owner-login');
    expect(r.status).toBe(200);
    expect(((await r.json()) as any).session.employee_id).toBe(12);
    expect(s.passwords).toEqual(['synthetic-strong-owner-password']);
    expect(s.calls).not.toContain('/auth/v1/signup');
    expect(s.calls).not.toContain('/auth/v1/token?grant_type=refresh_token');
    const unlocked = await bff.handle(req('unlock',{client:'yonetici',pin:'58291'},{cookie:cookieOf(r)}),'unlock');
    expect(unlocked.status).toBe(200);
    expect(s.passwords).toHaveLength(1);
  });
  it('enrolled owner can use the normal username and PIN form without a new verification challenge', async () => {
    const s = ownerFixture();
    const bff = new LoginBff(ownerEnv,s.fetcher);
    const enrolled = await bff.handle(req('owner-login',input),'owner-login');
    expect(enrolled.status).toBe(200);
    const before = s.calls.length;
    const wrong = await bff.handle(req('login',{client:'yonetici',username:'owner1',pin:'83924'},
      {cookie:cookieOf(enrolled)}),'login');
    expect(wrong.status).toBe(403);
    expect((await wrong.json()).accessToken).toBeUndefined();
    const right = await bff.handle(req('login',{client:'yonetici',username:'Öwner1',pin:'58291'},
      {cookie:cookieOf(wrong)}),'login');
    expect(right.status).toBe(200);
    expect((await right.json()).session.is_owner).toBe(true);
    const calls = s.calls.slice(before);
    expect(calls).toContain('/rest/v1/rpc/nohut_verify_pin');
    expect(calls).not.toContain('/auth/v1/token?grant_type=password');
    expect(calls).not.toContain('/auth/v1/factors/factor-1/challenge');
    expect(calls).not.toContain('/rest/v1/rpc/nohut_set_pin');
    expect(calls).not.toContain('/rest/v1/rpc/nohut_register_device');
  });
  it('normal owner login never releases a token to a mismatched provider or non-owner cookie', async () => {
    for (const options of [{wrongUuid:true},{owner:false}]) {
      const s = ownerFixture(options);
      const bff = new LoginBff(ownerEnv,s.fetcher);
      const r = await bff.handle(req('login',{client:'yonetici',username:'owner1',pin:'58291'},
        {cookie:COOKIE+'=synthetic-foreign-cookie'}),'login');
      expect(r.status).toBe(403);
      expect((await r.json()).accessToken).toBeUndefined();
      expect(s.calls).not.toContain('/rest/v1/rpc/nohut_verify_pin');
    }
  });
  it('replaces only the browser PIN after fresh owner verification; failed TOTP does not write a PIN', async () => {
    const s = ownerFixture();
    const bff = new LoginBff(ownerEnv,s.fetcher);
    const first = await bff.handle(req('owner-login',input),'owner-login');
    expect(first.status).toBe(200);
    const writes = () => s.calls.filter(x => x.endsWith('/nohut_set_pin')).length;
    const failed = await bff.handle(req('owner-login',{...input,code:'000000',pin:'83924'}),'owner-login');
    expect(failed.status).toBe(401);
    expect(failed.headers.get('Set-Cookie')).toBeNull();
    expect(writes()).toBe(1);
    expect(s.calls).toContain('/auth/v1/logout?scope=local');
    const reset = await bff.handle(req('owner-login',{...input,pin:'83924'}),'owner-login');
    expect(reset.status).toBe(200);
    expect(writes()).toBe(2);
    expect(s.calls).not.toContain('/auth/v1/signup');
    const old = await bff.handle(req('unlock',{client:'yonetici',pin:'58291'},{cookie:cookieOf(reset)}),'unlock');
    expect(old.status).toBe(403);
    const renewed = await bff.handle(req('unlock',{client:'yonetici',pin:'83924'},{cookie:cookieOf(reset)}),'unlock');
    expect(renewed.status).toBe(200);
  });
  it('blocks owner aliases from employee signup and PIN-only login without touching provider', async () => {
    const s=ownerFixture();
    const bff=new LoginBff(ownerEnv,s.fetcher);
    for (const username of ['Öwner1','owner1']) {
      expect((await bff.handle(req('activate',{username,code:'K7M2P9',pin:'58291'}),'activate')).status).toBe(403);
      expect((await bff.handle(req('login',{username,pin:'58291'}),'login')).status).toBe(401);
    }
    expect(s.calls).toEqual([]);
  });
  it('refuses unknown alias, wrong UUID, missing MFA and wrong TOTP; no cookie or PIN', async () => {
    for (const [opts,body] of [[{}, {...input,username:'another'}],[{wrongUuid:true},input],
      [{mfa:false},input],[{}, {...input,code:'000000'}],[{}, {...input,client:'personel'}]] as const) {
      const s=ownerFixture(opts);
      const r=await new LoginBff(ownerEnv,s.fetcher).handle(req('owner-login',body),'owner-login');
      expect(r.status).toBeGreaterThanOrEqual(400);
      expect(r.headers.get('Set-Cookie')).toBeNull();
      expect(s.calls).not.toContain('/rest/v1/rpc/nohut_register_device');
      expect(s.calls).not.toContain('/rest/v1/rpc/nohut_set_pin');
    }
  });
  it('database non-owner is refused even with configured provider identity', async () => {
    const s=ownerFixture({owner:false});
    const r=await new LoginBff(ownerEnv,s.fetcher).handle(req('owner-login',input),'owner-login');
    expect(r.status).toBe(403);
    expect(r.headers.get('Set-Cookie')).toBeNull();
    expect(s.calls).not.toContain('/rest/v1/rpc/nohut_set_pin');
  });
  it('employee activation still requires no real email, even with owner mapping configured', async () => {
    const s=fakeSupabase();
    const bff=new LoginBff(ownerEnv,s.fetcher);
    expect((await bff.handle(req('activate',{username:'yeni',code:'K7M2P9',pin:'58291'}),'activate')).status).toBe(200);
    expect(s.calls).toContain('/auth/v1/signup');
  });
});

describe('Login BFF', () => {
  it('login sets only an HttpOnly refresh cookie and returns the session', async () => {
    const s = fakeSupabase();
    const bff = new LoginBff(env, s.fetcher);
    const r = await bff.handle(req('login', { username: 'Deniz', pin: '58291' }), 'login');
    expect(r.status).toBe(200);
    const sc = r.headers.get('Set-Cookie') ?? '';
    expect(sc).toContain(`${COOKIE}=refresh-synthetic-1`);
    expect(sc).toMatch(/HttpOnly/);
    expect(sc).toMatch(/Secure/);
    expect(sc).toMatch(/SameSite=Strict/);
    expect(r.headers.get('Cache-Control')).toBe('no-store');
    const b = await r.json() as any;
    expect(b.session.username).toBe('deniz');
    expect(JSON.stringify(b)).not.toContain('refresh-synthetic');
    expect(s.calls).toContain('/rest/v1/rpc/nohut_register_device');
  });

  it('refuses another origin, bad input and wrong PINs; locks after 5', async () => {
    const s = fakeSupabase();
    const bff = new LoginBff(env, s.fetcher, new Throttle(5));
    expect((await bff.handle(req('login', { username: 'deniz', pin: '00000' }, { origin: 'https://evil.example' }), 'login')).status).toBe(403);
    expect((await bff.handle(req('login', { username: 'deniz', pin: '00000', deviceId: 'not-a-uuid' }), 'login')).status).toBe(400);
    for (let i = 0; i < 5; i++) {
      const r = await bff.handle(req('login', { username: 'deniz', pin: '00001' }), 'login');
      expect(((await r.json()) as any).error).toBe('invalid_credentials');
    }
    const blocked = await bff.handle(req('login', { username: 'deniz', pin: '58291' }), 'login');
    expect(blocked.status).toBe(429);
  });

  it('no password anywhere: a password alone cannot sign in, and activation stores the PIN-derived credential', async () => {
    const s = fakeSupabase();
    const bff = new LoginBff(env, s.fetcher);
    const pw = await bff.handle(req('login', { username: 'deniz', password: 'anything-long-enough' }), 'login');
    expect(pw.status).toBe(401);
    expect(s.calls).not.toContain('/auth/v1/token?grant_type=password');
    const signups: string[] = [];
    const spy = async (url: string, init?: RequestInit) => {
      if (url.endsWith('/auth/v1/signup')) signups.push(JSON.parse(String(init?.body)).password);
      return s.fetcher(url, init);
    };
    const act = await new LoginBff(env, spy).handle(req('activate', { username: 'yeni', code: 'k7m2p9', pin: '58291' }), 'activate');
    expect(act.status).toBe(200);
    expect(signups).toEqual([await pinPassword('58291', 'yeni')]);
    expect(signups[0]).not.toContain('58291');
  });

  it('unlock: the access token is released only after the PIN is verified', async () => {
    const s = fakeSupabase();
    const bff = new LoginBff(env, s.fetcher);
    const login = await bff.handle(req('login', { username: 'deniz', pin: '58291' }), 'login');
    const access = ((await login.json()) as any).accessToken;
    expect((await bff.handle(req('pin', { pin: '58291' }, { bearer: access }), 'pin')).status).toBe(200);
    let cookie = cookieOf(login);
    const wrong = await bff.handle(req('unlock', { pin: '00001' }, { cookie }), 'unlock');
    expect(wrong.status).toBe(403);
    const wb = (await wrong.json()) as any;
    expect(wb.error).toBe('invalid_pin');
    expect(wb.accessToken).toBeUndefined();
    cookie = cookieOf(wrong); // rotated even when the PIN was wrong
    const right = await bff.handle(req('unlock', { pin: '58291' }, { cookie }), 'unlock');
    expect(right.status).toBe(200);
    expect(((await right.json()) as any).accessToken).toMatch(/^access-token-synthetic-/);
    // The old (already rotated) refresh token no longer works.
    const replay = await bff.handle(req('unlock', { pin: '58291' }, { cookie }), 'unlock');
    expect(replay.status).toBe(401);
  });

  it('five wrong PINs: username + PIN sign-in needed and the cookie is cleared', async () => {
    const s = fakeSupabase();
    const bff = new LoginBff(env, s.fetcher, new Throttle(50));
    const login = await bff.handle(req('login', { username: 'deniz', pin: '58291' }), 'login');
    const access = ((await login.json()) as any).accessToken;
    await bff.handle(req('pin', { pin: '58291' }, { bearer: access }), 'pin');
    let cookie = cookieOf(login), last: Response | undefined;
    for (let i = 0; i < 5; i++) {
      last = await bff.handle(req('unlock', { pin: '00001' }, { cookie }), 'unlock');
      cookie = cookieOf(last);
    }
    expect(((await last!.json()) as any).error).toBe('password_required');
    expect(last!.headers.get('Set-Cookie')).toContain('Max-Age=0');
  });

  it('replacing a PIN needs the current PIN and moves the account credential with it', async () => {
    const s = fakeSupabase();
    const bff = new LoginBff(env, s.fetcher);
    const login = await bff.handle(req('login', { username: 'deniz', pin: '58291' }), 'login');
    const unlock = await bff.handle(req('unlock', { pin: '58291' }, { cookie: cookieOf(login) }), 'unlock');
    const later = ((await unlock.json()) as any).accessToken;
    const bare = await bff.handle(req('pin', { pin: '47302' }, { bearer: later }), 'pin');
    expect(((await bare.json()) as any).error).toBe('password_required');
    const wrong = await bff.handle(req('pin', { pin: '47302', currentPin: '00001' }, { bearer: later }), 'pin');
    expect(wrong.status).toBe(403);
    expect(((await wrong.json()) as any).error).toBe('invalid_credentials');
    const ok = await bff.handle(req('pin', { pin: '47302', currentPin: '58291' }, { bearer: later }), 'pin');
    expect(ok.status).toBe(200);
    expect(ok.headers.get('Set-Cookie')).toContain(COOKIE);
    expect(s.passwordChanged()).toBe(await pinPassword('47302', 'deniz'));
  });

  it('owner TOTP raises the session; a wrong code is refused', async () => {
    const s = fakeSupabase();
    const bff = new LoginBff(env, s.fetcher);
    const login = await bff.handle(req('login', { username: 'deniz', pin: '58291' }), 'login');
    const access = ((await login.json()) as any).accessToken;
    expect(((await (await bff.handle(req('mfa', { code: '000000' }, { bearer: access }), 'mfa')).json()) as any).error).toBe('invalid_code');
    const ok = await bff.handle(req('mfa', { code: '123456' }, { bearer: access }), 'mfa');
    expect(ok.status).toBe(200);
  });

  it('logout revokes and clears the cookie; unconfigured deployments say so', async () => {
    const s = fakeSupabase();
    const out = await new LoginBff(env, s.fetcher).handle(req('logout', {}, { bearer: 'access-token-synthetic-9' }), 'logout');
    expect(out.headers.get('Set-Cookie')).toContain('Max-Age=0');
    expect(s.calls).toContain('/rest/v1/rpc/nohut_logout');
    expect(s.calls).toContain('/auth/v1/logout?scope=local');
    expect(s.calls).not.toContain('/auth/v1/logout');
    const none = await new LoginBff({}, s.fetcher).handle(req('login', { username: 'deniz', pin: '00000' }), 'login');
    expect(none.status).toBe(503);
    expect(readCookie(new Request(ORIGIN, { headers: { Cookie: `a=b; ${COOKIE}=abc` } }))).toBe('abc');
  });

  it('activate: a 6-character code creates the account, links the employee, sets the PIN', async () => {
    const s = fakeSupabase();
    const bff = new LoginBff(env, s.fetcher);
    const r = await bff.handle(req('activate', { username: 'yeni', code: 'k7m2p9', pin: '58291' }), 'activate');
    expect(r.status).toBe(200);
    expect(s.calls).toContain('/auth/v1/signup');
    expect(s.calls).toContain('/rest/v1/rpc/nohut_activate_account');
    expect(cookieOf(r)).toContain(COOKIE);
  });

  it('activate: wrong code, bad shapes and throttling are refused without a session', async () => {
    const s = fakeSupabase();
    const bff = new LoginBff(env, s.fetcher);
    const bad = await bff.handle(req('activate', { username: 'yeni', code: 'AAAAAA', pin: '58291' }), 'activate');
    expect(bad.status).toBe(403);
    expect(((await bad.json()) as any).error).toBe('invalid_activation');
    expect(bad.headers.get('Set-Cookie')).toBeNull();
    for (const body of [
      { code: 'ABC' }, { code: 'K7M2P9', pin: '123' }, { code: 'K7M2P9', username: 'A' },
    ]) {
      const r = await bff.handle(req('activate', Object.assign({ username: 'yeni', code: 'K7M2P9', pin: '58291' } as Record<string, unknown>, body)), 'activate');
      expect(r.status, JSON.stringify(body)).toBe(400);
    }
    const locked = await bff.handle(req('activate', { username: 'yeni', code: 'LOCKED9'.slice(0, 6), pin: '58291' }), 'activate');
    expect([403, 429]).toContain(locked.status);
    let last = 0;
    for (let i = 0; i < 6; i++) {
      last = (await bff.handle(req('activate', { username: 'yeni', code: 'BBBBBB', pin: '58291' }), 'activate')).status;
    }
    expect(last).toBe(429);
  });
});
