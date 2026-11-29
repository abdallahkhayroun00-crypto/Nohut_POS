// Authorised cloud reads: the user's JWT calls `public.nohut_staff_state`; the
// database decides what this person may see (tables.view / menu.view). Only the
// PUBLISHABLE key is used. Anything the server did not return is simply absent.
import type { CloudConfig } from './cloud';
import type { OwnerOverview, OverviewOrder, Snapshot, StaffState } from './model';
import type { SessionInfo } from './session';

export class ReadRefused extends Error {
  constructor(readonly code: string) { super(code); }
}

export interface ReadSession {
  accessToken: string;
  deviceId: string;
  client: 'personel' | 'yonetici';
  info: SessionInfo;
}

const num = (v: unknown, d = 0) => (typeof v === 'number' && Number.isFinite(v) ? v : d);

export function toStaffState(raw: any): StaffState {
  const s = raw && typeof raw === 'object' ? raw : {};
  const list = (v: unknown): any[] => (Array.isArray(v) ? v : []);
  return {
    floorPlan: s.floorPlan && typeof s.floorPlan === 'object' ? s.floorPlan : {},
    employees: list(s.employees).map((e) => ({ id: num(e?.id), name: String(e?.name ?? ''), active: e?.active !== false })),
    localMenu: list(s.localMenu).map((p) => ({
      id: num(p?.id), name: String(p?.name ?? ''), category: String(p?.category ?? ''), price: num(p?.price),
      active: p?.active !== false, soldOut: p?.soldOut === true,
    })),
    orders: list(s.orders).filter((o) => o?.id != null).map((o) => ({
      id: num(o.id), dailyNumber: o.dailyNumber ?? undefined, numberDay: o.numberDay ?? undefined,
      source: o.source === 'Masa' ? 'Masa' : 'Gel-Al', table: o.table ?? undefined, createdAt: String(o.createdAt ?? ''),
      serviceStatus: o.serviceStatus ?? undefined,
      customer: o.customer ? { time: o.customer.time ?? undefined, channel: o.customer.channel === 'Telefon' ? 'Telefon' : 'Tezgahtan' } : undefined,
      totalCents: num(o.totalCents), paidCents: num(o.paidCents), dueCents: num(o.dueCents),
      serviceStartedAt: o.serviceStartedAt ?? undefined, readyAt: o.readyAt ?? undefined, deliveredAt: o.deliveredAt ?? undefined,
      guestChecks: list(o.guestChecks).map((g) => ({ id: num(g?.id), name: g?.name ?? undefined, balanceCents: num(g?.balanceCents) })),
      batches: list(o.batches).map((b) => ({
        id: b?.id ?? undefined, at: b?.at ?? undefined, staff: b?.staff ?? undefined,
        lines: list(b?.lines).map((l) => ({
          key: l?.key ?? undefined, productId: l?.productId ?? undefined, name: String(l?.name ?? ''),
          qty: num(l?.qty), price: num(l?.price), voided: l?.voided === true, correction: l?.correction === true,
        })),
      })),
    })),
    onlineOrders: [],
    staffNotices: [],
    platformWritable: {},
  };
}

export function toOverview(raw: any): OwnerOverview {
  const o = raw && typeof raw === 'object' ? raw : {};
  const list = (v: unknown): any[] => (Array.isArray(v) ? v : []);
  const order = (x: any): OverviewOrder => ({
    id: x?.id ?? undefined, dailyNumber: x?.dailyNumber ?? undefined, source: String(x?.source ?? ''), table: x?.table ?? undefined,
    createdAt: String(x?.createdAt ?? ''), closed: x?.closed === true, cancelled: x?.cancelled === true, status: x?.status ?? undefined,
    totalCents: num(x?.totalCents), paidCents: num(x?.paidCents), dueCents: num(x?.dueCents),
  });
  const hourly = list(o.hourly).map((n) => num(n));
  return {
    day: String(o.day ?? ''), cashCents: num(o.cashCents), cardCents: num(o.cardCents), orderCount: num(o.orderCount),
    orders: list(o.orders).map(order), openAccounts: list(o.openAccounts).map(order), online: list(o.online).map(order),
    staff: [], hourly: hourly.length === 24 ? hourly : Array.from({ length: 24 }, () => 0), reviews: [],
    employees: list(o.employees).map((e) => ({ id: num(e?.id), name: String(e?.name ?? ''), active: e?.active !== false })),
  };
}

async function rpc(cfg: CloudConfig, s: ReadSession, fn: string, args: Record<string, unknown>, fetcher: typeof fetch) {
  const res = await fetcher(`${cfg.url}/rest/v1/rpc/${fn}`, {
    method: 'POST',
    headers: { apikey: cfg.publishableKey, Authorization: `Bearer ${s.accessToken}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(args),
  });
  if (res.status === 401 || res.status === 403) throw new ReadRefused('auth_required');
  if (!res.ok) throw new ReadRefused('unavailable');
  return (await res.json()) as { status?: string; state?: unknown; overview?: unknown };
}

export async function readSnapshot(cfg: CloudConfig, s: ReadSession, fetcher: typeof fetch = (...a) => fetch(...a), now = new Date()): Promise<Snapshot> {
  const data = await rpc(cfg, s, 'nohut_staff_state', { p_device_id: s.deviceId, p_client: s.client }, fetcher);
  if (data.status !== 'ok') throw new ReadRefused(String(data.status ?? 'unavailable'));
  let overview: OwnerOverview | undefined;
  if (s.client === 'yonetici') {
    // The server decides (dashboard.view); a refusal just means no dashboard for this person.
    const ov = await rpc(cfg, s, 'nohut_owner_overview', { p_device_id: s.deviceId, p_client: s.client, p_day: null }, fetcher).catch(() => null);
    if (ov?.status === 'ok') overview = toOverview(ov.overview);
  }
  return {
    asOf: now.toISOString(),
    revision: 0,
    // The cloud copy cannot know whether the Windows POS is up; never claim it is.
    posOnline: false,
    pendingCommands: 0,
    session: {
      name: s.info.username ?? '',
      employeeId: s.info.employee_id ?? null,
      isOwner: s.info.is_owner === true,
      grants: s.info.grants ?? [],
    },
    staff: toStaffState(data.state),
    ...(overview ? { overview } : {}),
  };
}
