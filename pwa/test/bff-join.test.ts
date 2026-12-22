// One-app sign-in (owner 2026-12-18): username + PIN, new people wait for
// approval on the Nohut POS or a Yönetici phone. Synthetic Supabase only.
import { describe, expect, it } from 'vitest';
import { deviceLabel, LoginBff, Throttle, pinPassword, weakPin } from '../functions/_lib/bff';

const ORIGIN = 'https://nohut-personel.pages.dev';
const DEV = '2b1c9e0a-5d0f-4a4e-9b51-3f2d6a7c8e90';
const env = { SUPABASE_URL: 'https://synthetic-test.supabase.co', SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_synthetic_000000' };

function fake() {
  const accounts = new Map<string, string>(); // email -> derived password
  const state = new Map<string, string>(); // email -> pending | approved | rejected
  const live = new Map<string, string>(); // refresh -> email
  const access = new Map<string, string>(); // access -> email
  const calls: { path: string; auth: string }[] = [];
  const owners = new Set<string>(); // owner usernames (provider e-mail elsewhere)
  let n = 0, pinSet: string | null = null, deviceOwner: string | null = null;
  const device = { state: 'none', password: '', ownerEmail: 'synthetic-owner@example.invalid', requests: [] as any[] };
  const ok = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status });
  const tokens = (email: string) => {
    n++;
    const t = { access_token: `access-token-synthetic-${n}`, refresh_token: `refresh-synthetic-${n}`, expires_in: 3600 };
    live.set(t.refresh_token, email); access.set(t.access_token, email);
    return t;
  };
  const fetcher = async (url: string, init?: RequestInit) => {
    const path = url.replace(env.SUPABASE_URL, '');
    const headers = (init?.headers ?? {}) as Record<string, string>;
    calls.push({ path, auth: headers.Authorization ?? '' });
    const body = init?.body ? JSON.parse(String(init.body)) : {};
    const who = access.get(String(headers.Authorization ?? '').replace('Bearer ', '')) ?? '';
    if (path === '/auth/v1/token?grant_type=password') {
      return accounts.get(body.email) === body.password ? ok(tokens(body.email)) : ok({ error: 'invalid_grant' }, 400);
    }
    if (path === '/auth/v1/token?grant_type=refresh_token') {
      const email = live.get(body.refresh_token);
      if (!email) return ok({}, 400);
      live.delete(body.refresh_token);
      return ok(tokens(email));
    }
    if (path === '/rest/v1/rpc/nohut_link_create_account') {
      const email = `${body.p_username}@users.nohut.invalid`;
      if (accounts.has(email)) return ok('taken');
      accounts.set(email, body.p_password);
      return ok('created');
    }
    if (path === '/rest/v1/rpc/nohut_link_username_status') {
      const email = `${body.p_username}@users.nohut.invalid`;
      if (owners.has(body.p_username)) return ok({ status: 'owner' });
      const st = state.get(email);
      if (st === 'approved') return ok({ status: 'member', role: 'Personel' });
      return ok({ status: st === 'pending' ? 'pending' : 'new' });
    }
    if (path === '/rest/v1/rpc/nohut_device_request') {
      device.requests.push(body);
      if (device.state === 'none') device.state = 'pending';
      device.password = body.p_password;
      return ok({ status: device.state === 'approved' ? 'code_required' : device.state === 'confirmed' ? 'trusted' : device.state });
    }
    if (path === '/rest/v1/rpc/nohut_device_request_status') {
      if (body.p_password !== device.password) return ok({ status: 'not_found' });
      if (device.state !== 'approved') return ok({ status: device.state });
      if (!body.p_code) return ok({ status: 'code_required' });
      if (body.p_code !== '204913') return ok({ status: 'wrong_code' });
      device.state = 'confirmed';
      accounts.set(device.ownerEmail, body.p_password); // pin_reset: the PIN becomes the sign-in
      return ok({ status: 'confirmed' });
    }
    if (path === '/rest/v1/rpc/nohut_link_request') {
      // Live rule: only @users.nohut.invalid accounts have a link username.
      if (!who || !who.endsWith('@users.nohut.invalid')) return ok({ message: 'not_authenticated' }, 403);
      if (!state.has(who)) state.set(who, 'pending');
      return ok({ status: state.get(who) });
    }
    if (path === '/rest/v1/rpc/nohut_register_device') {
      if (deviceOwner && deviceOwner !== who) return ok({ message: 'device_revoked' }, 403);
      deviceOwner = who; return new Response(null, { status: 204 });
    }
    if (path === '/rest/v1/rpc/nohut_set_pin') { pinSet = body.p_pin; return new Response(null, { status: 204 }); }
    if (path === '/rest/v1/rpc/nohut_change_login') {
      const email = `${body.p_username}@users.nohut.invalid`;
      if (email !== who && accounts.has(email)) return ok({ status: 'taken' });
      accounts.delete(who); accounts.set(email, body.p_password);
      const token = String(headers.Authorization).replace('Bearer ', '');
      access.set(token, email); pinSet = body.p_pin;
      if (deviceOwner === who) deviceOwner = email; // same person, new name
      for (const [r, e] of live) if (e === who) live.set(r, email);
      return ok({ status: 'ok' });
    }
    if (path === '/rest/v1/rpc/nohut_whoami' && !who) return ok({ message: 'not_authenticated' }, 401);
    if (path === '/rest/v1/rpc/nohut_whoami') return ok({ status: 'ok', username: who.split('@')[0], role: 'Personel', has_pin: pinSet != null, grants: [] });
    return ok({}, 404);
  };
  return { fetcher, calls, state, accounts, owners, device, pin: () => pinSet };
}

function req(action: string, body: Record<string, unknown>, cookie?: string, client = 'personel') {
  const headers: Record<string, string> = { 'Content-Type': 'application/json', Origin: ORIGIN, 'CF-Connecting-IP': '203.0.113.9' };
  if (cookie) headers.Cookie = cookie;
  return new Request(`${ORIGIN}/api/auth/${action}`, { method: 'POST', headers, body: JSON.stringify({ deviceId: DEV, client, ...body }) });
}
const cookieOf = (r: Response) => (r.headers.get('Set-Cookie') ?? '').split(';')[0] ?? '';

describe('deviceLabel: app or website, browser, system and place', () => {
  const label = (ua: string, sent: unknown, cf?: object, country?: string) => {
    const r = new Request(`${ORIGIN}/api/auth/join`, { method: 'POST', headers: { 'User-Agent': ua, ...(country ? { 'CF-IPCountry': country } : {}) } });
    if (cf) Object.defineProperty(r, 'cf', { value: cf });
    return deviceLabel(r, sent);
  };
  const chrome = 'Mozilla/5.0 (Linux; Android 14; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  const iphone = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1';
  it('says what the person uses and where', () => {
    expect(label(chrome, 'PWA', { country: 'FR', city: 'Paris' })).toBe('PWA · Chrome · Android · Yer: Paris, Fransa');
    expect(label(iphone, 'Web', { country: 'TR', city: 'Istanbul' })).toBe('Web · Safari · iPhone · Yer: Istanbul, Türkiye');
    expect(label(chrome.replace('Mobile Safari', 'Mobile Safari/537.36 EdgA/131'), 'Web')).toBe('Web · Edge · Android');
    expect(label('Dart/3.9 (dart:io)', 'Samsung SM-A546B · Android 14', undefined, 'TR')).toBe('APK · Samsung SM-A546B · Android 14 · Yer: Türkiye');
    expect(label('Dart/3.9 (dart:io)', 'Android', undefined, 'XX')).toBe('APK · Android');
  });
  it('keeps the real place when the phone sends a long or odd text', () => {
    const l = label('Dart/3.9 (dart:io)', `Yer: Paris, Fransa <b>${'x'.repeat(200)}`, undefined, 'TR');
    expect(l.length).toBeLessThanOrEqual(60);
    expect(l.endsWith(' · Yer: Türkiye')).toBe(true);
    expect(l).not.toContain('<');
  });
});

describe('join: username + PIN with approval', () => {
  it('weak PINs follow the database rules', () => {
    // Owner 2026-12-19: any 5 digits, simple ones included; only the format is checked.
    for (const p of ['1234', '123456', 'abcde', '']) expect(weakPin(p)).toBe(true);
    for (const p of ['11111', '12345', '54321', '48263']) expect(weakPin(p)).toBe(false);
  });

  it('a new username creates an account without access and waits; approval then signs in', async () => {
    const f = fake();
    const bff = new LoginBff(env, f.fetcher, new Throttle());
    const first = await bff.handle(req('join', { username: 'Selma', pin: '48263', label: 'Android' }), 'join');
    expect(first.status).toBe(202);
    expect(await first.json()).toEqual({ pending: true });
    expect(f.accounts.get('selma@users.nohut.invalid')).toBe(await pinPassword('48263', 'selma'));
    // The anonymous account call carries only the publishable key.
    expect(f.calls.find((c) => c.path.endsWith('nohut_link_create_account'))!.auth).toBe('');
    // Nothing is registered or given a PIN while pending.
    expect(f.calls.some((c) => c.path.endsWith('nohut_register_device'))).toBe(false);
    let cookie = cookieOf(first);
    const waiting = await bff.handle(req('join-status', { username: 'selma', pin: '48263' }, cookie), 'join-status');
    expect(waiting.status).toBe(202);
    cookie = cookieOf(waiting);
    const grants = f.calls.filter((c) => c.path === '/auth/v1/token?grant_type=password').length;
    f.state.set('selma@users.nohut.invalid', 'approved');
    const done = await bff.handle(req('join-status', { username: 'selma', pin: '48263' }, cookie), 'join-status');
    expect(done.status).toBe(200);
    const body = await done.json();
    expect(body.session.username).toBe('selma');
    expect(f.pin()).toBe('48263');
    // Polling used refresh tokens; only the approved step signed in with the PIN.
    expect(f.calls.filter((c) => c.path === '/auth/v1/token?grant_type=password').length).toBe(grants + 1);
  });

  it('a known member signs in at once; a wrong PIN for a taken name is refused', async () => {
    const f = fake();
    const bff = new LoginBff(env, f.fetcher, new Throttle());
    f.accounts.set('test-personel@users.nohut.invalid', await pinPassword('48263', 'test-personel'));
    f.state.set('test-personel@users.nohut.invalid', 'approved');
    const ok = await bff.handle(req('join', { username: 'test-personel', pin: '48263' }), 'join');
    expect(ok.status).toBe(200);
    const wrong = await bff.handle(req('join', { username: 'test-personel', pin: '51974' }), 'join');
    expect(wrong.status).toBe(401);
    expect(await wrong.json()).toEqual({ error: 'invalid_credentials' });
  });

  it('owner on a new device: POS Onayla, then the POS code; no password form (2026-12-20)', async () => {
    const f = fake();
    f.owners.add('omer1');
    f.state.set('synthetic-owner@example.invalid', 'approved'); // the owner is a member
    const ownerEnv = { ...env, NOHUT_OWNER_EMAIL: 'synthetic-owner@example.invalid' };
    const bff = new LoginBff(ownerEnv, f.fetcher, new Throttle());
    const r = await bff.handle(req('join', { username: 'omer1', pin: '48263' }, undefined, 'yonetici'), 'join');
    expect(r.status).toBe(202);
    expect(await r.json()).toEqual({ pending: true, device: true });
    expect(r.headers.get('Set-Cookie')).toBeNull(); // no session before the POS
    expect(f.calls.some((c) => c.path.endsWith('nohut_link_create_account'))).toBe(false);
    expect(f.calls.some((c) => c.path.endsWith('nohut_register_device'))).toBe(false);
    expect(f.device.requests[0].p_password).toBe(await pinPassword('48263', 'omer1'));
    const poll = (code?: string) => bff.handle(req('join-status',
      { username: 'omer1', pin: '48263', device: true, ...(code ? { code } : {}) }, undefined, 'yonetici'), 'join-status');
    expect((await poll()).status).toBe(202);
    f.device.state = 'approved'; // Onayla on the Nohut POS
    const ask = await poll();
    expect(await ask.json()).toEqual({ pending: true, device: true, codeRequired: true });
    const wrong = await poll('111111');
    expect(wrong.status).toBe(403);
    expect(await wrong.json()).toEqual({ error: 'wrong_code' });
    const done = await poll('204913');
    expect(done.status).toBe(200);
    expect((await done.json()).session.username).toBe('synthetic-owner');
    expect(f.pin()).toBe('48263');
    // The owner signs in with the configured provider e-mail, never a client value.
    const grant = f.calls.filter((c) => c.path === '/auth/v1/token?grant_type=password');
    expect(grant.length).toBe(1);
  });

  it('another phone (wrong PIN) cannot read or confirm the request', async () => {
    const f = fake();
    f.owners.add('omer1');
    const bff = new LoginBff({ ...env, NOHUT_OWNER_EMAIL: 'synthetic-owner@example.invalid' }, f.fetcher, new Throttle());
    await bff.handle(req('join', { username: 'omer1', pin: '48263' }, undefined, 'yonetici'), 'join');
    f.device.state = 'approved';
    const other = await bff.handle(req('join-status', { username: 'omer1', pin: '11111', device: true, code: '204913' }, undefined, 'yonetici'), 'join-status');
    expect(other.status).toBe(403);
    expect(await other.json()).toEqual({ error: 'code_expired' });
    expect(f.device.state).toBe('approved');
  });

  it('a member whose PIN does not match gets "wrong PIN", not a new account', async () => {
    const f = fake();
    f.state.set('veli@users.nohut.invalid', 'approved'); // member made elsewhere, other provider password
    const bff = new LoginBff(env, f.fetcher, new Throttle());
    const r = await bff.handle(req('join', { username: 'veli', pin: '48263' }), 'join');
    expect(r.status).toBe(401);
    expect(await r.json()).toEqual({ error: 'invalid_credentials' });
    expect(f.accounts.size).toBe(0);
  });

  it('calls fetch as a plain function (Cloudflare refuses fetch with another this)', async () => {
    const f = fake();
    let self: unknown = 'unset';
    const strict = function (this: unknown, input: string, init?: RequestInit) { self = this; return f.fetcher(input, init); };
    const bff = new LoginBff(env, strict, new Throttle());
    await bff.handle(req('join', { username: 'ali', pin: '48263' }), 'join');
    expect(self).toBeUndefined();
  });

  it('rejected requests and weak PINs get no session; a phone id of another person asks for a new one', async () => {
    const f = fake();
    const bff = new LoginBff(env, f.fetcher, new Throttle());
    const weak = await bff.handle(req('join', { username: 'ali', pin: '1234' }), 'join');
    expect(weak.status).toBe(400);
    expect(f.accounts.size).toBe(0);
    await bff.handle(req('join', { username: 'ali', pin: '48263' }), 'join');
    f.state.set('ali@users.nohut.invalid', 'rejected');
    const no = await bff.handle(req('join', { username: 'ali', pin: '48263' }), 'join');
    expect(no.status).toBe(403);
    expect(await no.json()).toEqual({ error: 'link_rejected' });

    f.accounts.set('ayse1@users.nohut.invalid', await pinPassword('48263', 'ayse1'));
    f.accounts.set('burak1@users.nohut.invalid', await pinPassword('48263', 'burak1'));
    f.state.set('ayse1@users.nohut.invalid', 'approved');
    f.state.set('burak1@users.nohut.invalid', 'approved');
    expect((await bff.handle(req('join', { username: 'ayse1', pin: '48263' }), 'join')).status).toBe(200);
    const clash = await bff.handle(req('join', { username: 'burak1', pin: '48263' }), 'join');
    expect(clash.status).toBe(409);
    expect(await clash.json()).toEqual({ error: 'device_in_use' });
  });
});

describe('username check before the PIN step', () => {
  it('answers member/new from the database, creates nothing and is rate limited', async () => {
    const seen: string[] = [];
    const fetcher = async (input: string, init?: RequestInit) => {
      seen.push(input);
      const p = JSON.parse(String(init?.body ?? '{}'));
      const body = p.p_username === 'ayse1' ? { status: 'member', role: 'Personel' } : p.p_username === 'broken1' ? {} : { status: 'new' };
      return new Response(JSON.stringify(body), { status: 200 });
    };
    const bff = new LoginBff(env, fetcher, new Throttle());
    const known = await bff.handle(req('check', { username: 'Ayse1' }), 'check');
    expect(await known.json()).toEqual({ status: 'member', role: 'Personel' });
    const unknown = await bff.handle(req('check', { username: 'ayse2' }), 'check');
    expect(await unknown.json()).toEqual({ status: 'new' });
    const malformed = await bff.handle(req('check', { username: 'broken1' }), 'check');
    expect(malformed.status).toBe(503);
    const bad = await bff.handle(req('check', { username: 'a' }), 'check');
    expect(await bad.json()).toEqual({ status: 'invalid' });
    expect(seen.every((u) => u.endsWith('/rest/v1/rpc/nohut_link_username_status'))).toBe(true);
    let last = 200;
    for (let i = 0; i < 40; i++) last = (await bff.handle(req('check', { username: 'ayse2' }), 'check')).status;
    expect(last).toBe(429);
  });
});


describe('account: change PIN and username (owner 2026-12-22)', () => {
  const setup = async () => {
    const f = fake(), bff = new LoginBff(env, f.fetcher, new Throttle());
    for (const [name, pin] of [['selma', '48263'], ['deniz', '51974']] as const) {
      f.accounts.set(`${name}@users.nohut.invalid`, await pinPassword(pin, name));
      f.state.set(`${name}@users.nohut.invalid`, 'approved');
    }
    const body = await (await bff.handle(req('join', { username: 'selma', pin: '48263' }), 'join')).json();
    const change = (b: Record<string, unknown>, token = body.accessToken) => {
      const r = req('account', b);
      if (token) r.headers.set('Authorization', `Bearer ${token}`);
      return bff.handle(r, 'account');
    };
    return { f, bff, change };
  };
  const err = async (r: Response) => [r.status, (await r.json()).error];

  it('the new PIN works and the old one no longer does', async () => {
    const { f, bff, change } = await setup();
    const r = await change({ currentPin: '48263', pin: '73519' });
    expect(r.status).toBe(200);
    expect((await r.json()).session.username).toBe('selma');
    expect(f.pin()).toBe('73519');
    expect((await bff.handle(req('join', { username: 'selma', pin: '73519' }), 'join')).status).toBe(200);
    expect((await bff.handle(req('join', { username: 'selma', pin: '48263' }), 'join')).status).toBe(401);
  });

  it('a new username keeps the PIN', async () => {
    const { bff, change } = await setup();
    const r = await change({ currentPin: '48263', username: 'Selma.K' });
    expect((await r.json()).session.username).toBe('selma.k');
    expect((await bff.handle(req('login', { username: 'selma.k', pin: '48263' }), 'login')).status).toBe(200);
  });

  it('refuses a wrong PIN, a bad PIN, a taken or bad name, and no session', async () => {
    const { f, change } = await setup();
    expect(await err(await change({ currentPin: '11111', pin: '73519' }))).toEqual([403, 'invalid_pin']);
    expect(await err(await change({ currentPin: '48263', pin: '123' }))).toEqual([400, 'weak_pin']);
    expect(await err(await change({ currentPin: '48263', username: 'deniz' }))).toEqual([409, 'username_taken']);
    expect(await err(await change({ currentPin: '48263', username: 'a b' }))).toEqual([400, 'invalid_username']);
    expect(await err(await change({ currentPin: '48263', pin: '73519' }, ''))).toEqual([401, 'auth_required']);
    expect(f.accounts.get('selma@users.nohut.invalid')).toBe(await pinPassword('48263', 'selma'));
  });
});
