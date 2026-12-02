// @vitest-environment happy-dom
// Browser session client against a fake BFF. Synthetic only.
import { beforeEach, describe, expect, it } from 'vitest';
import { SessionClient, authMessage, deviceId, hasStoredSession } from '../src/shared/session';

function bff(script: Record<string, { status: number; body: unknown }>) {
  const calls: { url: string; body: any; auth: string | null }[] = [];
  const fetcher = (async (url: string, init?: RequestInit) => {
    const action = url.split('/').pop()!;
    calls.push({ url, body: JSON.parse(String(init?.body)), auth: new Headers(init?.headers).get('Authorization') });
    const r = script[action] ?? { status: 404, body: {} };
    return new Response(JSON.stringify(r.body), { status: r.status });
  }) as unknown as typeof fetch;
  return { fetcher, calls };
}
const ok = { session: { status: 'ok', username: 'deniz', has_pin: false }, accessToken: 'access-synthetic-1', expiresIn: 3600 };

describe('session client', () => {
  beforeEach(() => localStorage.clear());

  it('keeps a stable random device id; no secret is stored in the browser', async () => {
    const a = deviceId();
    expect(deviceId()).toBe(a);
    const b = bff({ login: { status: 200, body: ok } });
    const c = new SessionClient('personel', b.fetcher);
    const r = await c.login('deniz', '58291');
    expect(r.ok).toBe(true);
    expect(c.accessToken).toBe('access-synthetic-1');
    expect(hasStoredSession()).toBe(true);
    const stored = JSON.stringify({ ...localStorage });
    expect(stored).not.toContain('synthetic-pass-1');
    expect(stored).not.toContain('access-synthetic-1');
    expect(b.calls[0]!.body.client).toBe('personel');
  });

  it('activate normalises the 6-character code and sends no hyphen/space', async () => {
    const b = bff({ activate: { status: 200, body: ok } });
    await new SessionClient('yonetici', b.fetcher).activate('ayse', 'k7m-2p9 ', '58291');
    expect(b.calls[0]!.body.code).toBe('K7M2P9');
    expect(b.calls[0]!.body.client).toBe('yonetici');
  });

  it('errors are mapped to Turkish and a revoked session clears the flag', async () => {
    const b = bff({ unlock: { status: 403, body: { error: 'password_required' } }, login: { status: 401, body: { error: 'invalid_credentials' } } });
    const c = new SessionClient('personel', b.fetcher);
    expect((await c.login('deniz', '00000')).ok).toBe(false);
    localStorage.setItem('nohut.hasSession', '1');
    const r = await c.unlock('58291');
    expect(r.ok).toBe(false);
    expect(hasStoredSession()).toBe(false);
    expect(authMessage('password_required')).toContain('Kullanıcı adı ve PIN ile');
    expect(authMessage('weird')).toBe('İşlem tamamlanamadı.');
  });

  it('refuses incomplete sign-in responses even when HTTP succeeds', async () => {
    for (const body of [
      {}, {ok:true}, {session:{status:'ok'}},
      {accessToken:'',session:{status:'ok'}},
      {accessToken:'synthetic',session:{status:'session_revoked'}},
      {accessToken:'synthetic'},
      {accessToken:'synthetic',session:{status:'ok'},expiresIn:0},
    ]) {
      const b=bff({login:{status:200,body:ok},unlock:{status:200,body}});
      const c=new SessionClient('yonetici',b.fetcher);
      expect((await c.login('deniz','58291')).ok).toBe(true);
      expect((await c.unlock('58291')).ok).toBe(false);
      expect(c.accessToken).toBe('');
      expect(hasStoredSession()).toBe(false);
    }
  });

  it('accepts explicit PIN acknowledgement but rejects a malformed one', async () => {
    for(const acknowledged of [true,false]) {
      const b=bff({login:{status:200,body:ok},pin:{status:200,body:acknowledged?{ok:true}:{}}});
      const c=new SessionClient('personel',b.fetcher);
      await c.login('deniz','58291');
      expect((await c.setPin('58291')).ok).toBe(acknowledged);
      expect(c.accessToken).toBe(ok.accessToken);
    }
  });

  it('a network failure is reported, not thrown', async () => {
    const c = new SessionClient('personel', (async () => { throw new Error('offline'); }) as unknown as typeof fetch);
    expect(await c.login('deniz', '00000')).toEqual({ ok: false, error: 'unavailable', status: 0 });
  });

  it('the access token is sent as a bearer only to the PIN endpoint', async () => {
    const b = bff({ login: { status: 200, body: ok }, pin: { status: 200, body: { ok: true } } });
    const c = new SessionClient('personel', b.fetcher);
    await c.login('deniz', '58291');
    await c.setPin('58291');
    expect(b.calls[0]!.auth).toBeNull();
    expect(b.calls[1]!.auth).toBe('Bearer access-synthetic-1');
  });
  it('a disabled account clears the active session and remembered flag', async () => {
    for (const client of ['personel', 'yonetici'] as const) {
      const b = bff({ login: { status: 200, body: ok }, unlock: { status: 403, body: { error: 'inactive' } } });
      const c = new SessionClient(client, b.fetcher);
      expect((await c.login('deniz','58291')).ok).toBe(true);
      expect(hasStoredSession()).toBe(true);
      expect(await c.unlock('58291')).toEqual({ ok: false, error: 'inactive', status: 403 });
      expect(c.accessToken).toBe('');
      expect(hasStoredSession()).toBe(false);
      expect(authMessage('inactive')).toContain('devre dışı');
    }
  });

});
