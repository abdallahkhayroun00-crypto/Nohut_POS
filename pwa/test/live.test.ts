// @vitest-environment happy-dom
import { describe, expect, it } from 'vitest';
import { interactionBusy, watermarkReader } from '../src/shared/live';

const env = { VITE_SUPABASE_URL: 'https://abc.supabase.co', VITE_SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_' + 'x'.repeat(24) };
const sess = { accessToken: 'jwt', deviceId: 'dev', client: 'yonetici' as const, info: {} as never };

describe('watermark reader', () => {
  it('posts identity-free arguments with the user JWT and keeps only string marks', async () => {
    let seen: { url: string; init: RequestInit } | null = null;
    const read = watermarkReader(env, () => sess, (async (url: string, init: RequestInit) => {
      seen = { url, init };
      return new Response(JSON.stringify({ status: 'ok', marks: { ledger: '5:7', evil: 3 }, lastSyncAt: '2026-12-06T10:00:00.000Z' }), { status: 200 });
    }) as never);
    const r = await read();
    expect(r.marks).toEqual({ ledger: '5:7' });
    expect(r.lastSyncAt).toBe('2026-12-06T10:00:00.000Z');
    expect(seen!.url).toBe('https://abc.supabase.co/rest/v1/rpc/nohut_sync_watermark');
    expect((seen!.init.headers as Record<string, string>).Authorization).toBe('Bearer jwt');
    expect(JSON.parse(seen!.init.body as string)).toEqual({ p_device_id: 'dev', p_client: 'yonetici' });
  });

  it('refuses unauthorized, refused and unconfigured states', async () => {
    const mk = (status: number, body: unknown, cfg = env, s: typeof sess | null = sess) =>
      watermarkReader(cfg, () => s, (async () => new Response(JSON.stringify(body), { status })) as never);
    await expect(mk(401, {})()).rejects.toThrow();
    await expect(mk(200, { status: 'forbidden' })()).rejects.toThrow('watermark_refused');
    await expect(mk(200, {}, {} as never)()).rejects.toThrow('not_configured');
    await expect(mk(200, {}, env, null)()).rejects.toThrow('not_configured');
  });

  it('does not reload while the person is typing or a dialog is open', () => {
    document.body.innerHTML = '<input id="a"><div class="sheet"></div>';
    expect(interactionBusy()).toBe(true);
    document.body.innerHTML = '<p>idle</p>';
    expect(interactionBusy()).toBe(false);
    document.body.innerHTML = '<input id="a">';
    (document.getElementById('a') as HTMLInputElement).focus();
    expect(interactionBusy()).toBe(true);
  });
});
