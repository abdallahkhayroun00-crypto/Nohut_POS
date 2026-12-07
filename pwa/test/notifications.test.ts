import { describe, expect, it } from 'vitest';
import { readNotifications, toNotificationFeed } from '../src/shared/cloud-read';

const cfg = { url: 'https://synthetic.supabase.co', publishableKey: 'synthetic' };
const session = { accessToken: 'synthetic-access', deviceId: 'synthetic-device', client: 'yonetici' as const,
  info: { status: 'ok', is_owner: true, permission_version: 9 } };
const event = { id: 'test:1', category: 'order.new', severity: 'info', title: 'Yeni sipariş',
  body: 'Synthetic', createdAt: '2026-12-06T11:00:00Z', read: false, deepLink: 'https://untrusted.test', secret: 'never' };
const payload = { items: [event], unreadCount: 7, syncMeta: { stale: true, calculatedAt: '2026-12-06T11:00:00Z' } };

describe('cloud notification feed', () => {
  it('keeps server unread total, freshness, and only display fields', async () => {
    const f = (async (url: string, init: RequestInit) => {
      expect(url).toBe(cfg.url + '/rest/v1/rpc/nohut_notifications_list');
      expect(JSON.parse(init.body as string)).toEqual({ p_device_id: session.deviceId, p_client: 'yonetici', p_permission_version: 9, p_limit: 50 });
      expect(new Headers(init.headers).get('Authorization')).toBe('Bearer synthetic-access');
      return new Response(JSON.stringify(payload));
    }) as typeof fetch;
    const feed = await readNotifications(cfg, session, f);
    expect(feed?.unreadCount).toBe(7);
    expect(feed?.stale).toBe(true);
    expect(feed?.items[0]?.read).toBe(false);
    expect(JSON.stringify(feed)).not.toMatch(/deepLink|secret|untrusted/);
  });
  it('distinguishes valid empty from malformed, refused and duplicate results', async () => {
    expect(toNotificationFeed({ items: [], unreadCount: 0, syncMeta: { stale: false } })?.items).toEqual([]);
    expect(toNotificationFeed({ ...payload, unreadCount: 0 })).toBeUndefined();
    expect(toNotificationFeed({ ...payload, items: [event, event] })).toBeUndefined();
    expect(toNotificationFeed({ ...payload, items: [{ ...event, read: 'false' }] })).toBeUndefined();
    expect(await readNotifications(cfg, session, (async () => new Response('{}', { status: 403 })) as typeof fetch)).toBeUndefined();
  });
  it('does not query without a verified permission version and eligible session', async () => {
    const f = (async () => { throw new Error('must not fetch'); }) as typeof fetch;
    expect(await readNotifications(cfg, { ...session, info: { status: 'ok', is_owner: true } }, f)).toBeUndefined();
    expect(await readNotifications(cfg, { ...session, info: { status: 'ok', permission_version: 9, grants: [] } }, f)).toBeUndefined();
  });
});
