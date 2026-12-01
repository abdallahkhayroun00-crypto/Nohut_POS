import { describe, expect, it } from 'vitest';
import { ReadRefused, readSnapshot, toStaffState } from '../src/shared/cloud-read';

const cfg = { url: 'https://synthetic-test.supabase.co', publishableKey: 'sb_publishable_synthetic_000000' };
const sess = { accessToken: 'access-synthetic-1', deviceId: '2b1c9e0a-5d0f-4a4e-9b51-3f2d6a7c8e90', client: 'personel' as const,
  info: { status: 'ok', username: 'deniz', employee_id: 5, grants: ['tables.view'] } };
const state = {
  localMenu: [{ id: 42, name: 'Falafel', category: 'Dürüm', price: 125.5, active: true, soldOut: false }],
  orders: [{ id: 101, source: 'Masa', table: 7, createdAt: '2026-11-29T10:00:00Z', totalCents: 25100, paidCents: 0, dueCents: 25100,
    batches: [{ id: 1, staff: 'Deniz', lines: [{ key: 'k1', productId: 42, name: 'Falafel', qty: 2, price: 125.5 }] }], guestChecks: [] },
    { id: null, source: 'Masa' }],
};
const fetcher = (body: unknown, status = 200) => (async () => new Response(JSON.stringify(body), { status })) as unknown as typeof fetch;

describe('cloud read', () => {
  it('maps the server projection and never claims the POS is online', async () => {
    const snap = await readSnapshot(cfg, sess, fetcher({ status: 'ok', state }));
    expect(snap.staff.orders).toHaveLength(1);
    expect(snap.staff.orders[0]!.batches[0]!.lines[0]!.price).toBe(125.5);
    expect(snap.staff.localMenu[0]!.id).toBe(42);
    expect(snap.posOnline).toBe(false);
    expect(snap.asOf).toBe('');
    expect(Number.isFinite(Date.parse(snap.fetchedAt!))).toBe(true);
    expect(snap.session.name).toBe('deniz');
  });
  it('refuses non-ok statuses and auth failures', async () => {
    await expect(readSnapshot(cfg, sess, fetcher({ status: 'forbidden' }))).rejects.toThrow(ReadRefused);
    await expect(readSnapshot(cfg, sess, fetcher({}, 401))).rejects.toMatchObject({ code: 'auth_required' });
  });
  it('sends only the bearer token and the publishable key', async () => {
    let seen: Headers | undefined;
    const f = (async (_u: string, init?: RequestInit) => { seen = new Headers(init?.headers); return new Response(JSON.stringify({ status: 'ok', state: {} })); }) as unknown as typeof fetch;
    await readSnapshot(cfg, sess, f);
    expect(seen!.get('apikey')).toBe(cfg.publishableKey);
    expect(seen!.get('Authorization')).toBe('Bearer access-synthetic-1');
  });
  it('reads only the linked employee week using current permission version and preserves own notes but drops payroll fields', async () => {
    const user = { ...sess, info: { ...sess.info, grants: ['shifts.self'], permission_version: 7 } };
    const reply = { today: '2026-11-30', employee: { id: 5 }, syncMeta: { stale: true },
      week: { weekStart: '2026-11-30', work: [{ id: 'w1', start: '2026-11-30T07:00:00Z',
        end: '2026-11-30T15:00:00Z', breakMinutes: 0, voided: false, note: 'private', updatedAt: '2026-11-30T15:00:00.123456+00:00' }],
        plans: [{ id: 'p1', date: '2026-12-01', start: '05:00', end: '23:00',
          dayOff: false, endsNextDay: false, cancelled: false }], pay: { earnedCents: 123 } } };
    const f = (async (url: string, init?: RequestInit) => {
      if (url.endsWith('nohut_workforce_own_week')) {
        expect(JSON.parse(init!.body as string)).toEqual({ p_device_id: sess.deviceId,
          p_client: 'personel', p_permission_version: 7, p_week_start: null });
        return new Response(JSON.stringify(reply));
      }
      return new Response(JSON.stringify({ status: 'ok', state }));
    }) as unknown as typeof fetch;
    const result = await readSnapshot(cfg, user, f);
    expect(result.ownWorkWeek?.work).toHaveLength(1);
    expect(result.ownWorkWeek?.plans[0]?.end).toBe('23:00');
    expect(result.ownWorkWeek?.stale).toBe(true);
    expect(result.ownWorkWeek?.work[0]?.note).toBe('private');
    expect(result.ownWorkWeek?.work[0]?.updatedAt).toBe('2026-11-30T15:00:00.123456+00:00');
    expect(JSON.stringify(result.ownWorkWeek)).not.toMatch(/earnedCents/);
    reply.employee.id = 99;
    expect((await readSnapshot(cfg, user, f)).ownWorkWeek).toBeUndefined();
  });
  it('tolerates garbage', () => { expect(toStaffState(null).orders).toEqual([]); });

  it('Yönetici also reads the overview; a refusal just omits it', async () => {
    const ov = { day: '2026-11-29', cashCents: 6000, cardCents: 4000, orderCount: 2, hourly: Array.from({ length: 24 }, (_, i) => (i === 9 ? 2 : 0)), orders: [{ id: 1, source: 'Masa', createdAt: 'x', totalCents: 10000 }] };
    const f = (async (u: string) => new Response(JSON.stringify(u.endsWith('nohut_owner_overview') ? { status: 'ok', overview: ov } : { status: 'ok', state: {} }))) as unknown as typeof fetch;
    const y = { ...sess, client: 'yonetici' as const };
    const snap = await readSnapshot(cfg, y, f);
    expect(snap.overview?.cashCents).toBe(6000);
    expect(snap.overview?.hourly[9]).toBe(2);
    const g = (async (u: string) => new Response(JSON.stringify(u.endsWith('nohut_owner_overview') ? { status: 'forbidden' } : { status: 'ok', state: {} }))) as unknown as typeof fetch;
    expect((await readSnapshot(cfg, y, g)).overview).toBeUndefined();
  });
});
