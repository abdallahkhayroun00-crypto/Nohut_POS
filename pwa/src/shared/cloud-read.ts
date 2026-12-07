// Authorised cloud reads: the user's JWT calls `public.nohut_staff_state`; the
// database decides what this person may see (tables.view / menu.view). Only the
// PUBLISHABLE key is used. Anything the server did not return is simply absent.
import type { CloudConfig } from './cloud';
import type { NotificationFeed, OwnerOverview, OverviewOrder, Snapshot, StaffState } from './model';
import type { SessionInfo } from './session';
import { readChannelSales } from './overview-channels';
import { istanbulMonth, toFinanceMonth } from './finance-cloud-read';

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
    channelSales: readChannelSales(o),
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
  return (await res.json()) as { status?: string; state?: unknown; overview?: unknown; view?: unknown; syncMeta?: unknown };
}

/** Reject malformed/partial data instead of pretending there are no alerts. */
export function toNotificationFeed(raw: any): NotificationFeed | undefined {
  if (!Array.isArray(raw?.items) || raw.items.length > 100 ||
      !Number.isSafeInteger(raw.unreadCount) || raw.unreadCount < 0 ||
      typeof raw.syncMeta?.stale !== 'boolean') return undefined;
  const ids = new Set<string>();
  const stamp = (v: unknown) => typeof v === 'string' && Number.isFinite(Date.parse(v));
  for (const x of raw.items) {
    if (!x || typeof x.id !== 'string' || !x.id || ids.has(x.id) ||
        typeof x.category !== 'string' || typeof x.severity !== 'string' ||
        typeof x.title !== 'string' || typeof x.body !== 'string' ||
        !stamp(x.createdAt) || typeof x.read !== 'boolean') return undefined;
    ids.add(x.id);
  }
  if (raw.unreadCount < raw.items.filter((x: any) => !x.read).length) return undefined;
  return {
    items: raw.items.map((x: any) => ({ id: x.id, category: x.category, severity: x.severity,
      title: x.title, body: x.body, createdAt: x.createdAt, read: x.read })),
    unreadCount: raw.unreadCount,
    stale: raw.syncMeta.stale,
    calculatedAt: stamp(raw.syncMeta.calculatedAt) ? raw.syncMeta.calculatedAt : undefined,
  };
}

/** Strictly self-scoped response; do not expose payroll or private notes here. */
export function toOwnWorkWeek(raw: any, employeeId: number): Snapshot['ownWorkWeek'] {
  const w = raw?.week;
  const day = (v: unknown) => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) &&
    Number.isFinite(Date.parse(v)) && new Date(v).toISOString().slice(0, 10) === v;
  const time = (v: unknown) => typeof v === 'string' && /^([01]\d|2[0-3]):[0-5]\d$/.test(v);
  const stamp = (v: unknown) => typeof v === 'string' && Number.isFinite(Date.parse(v));
  if (raw?.employee?.id !== employeeId || !day(raw.today) || !day(w?.weekStart) ||
      !Array.isArray(w.work) || !Array.isArray(w.plans)) return undefined;
  if (!w.work.every((x: any) => x && typeof x.id === 'string' && stamp(x.start) &&
      (x.end == null || stamp(x.end)) && Number.isInteger(x.breakMinutes) && x.breakMinutes >= 0 && x.voided === false) ||
      !w.plans.every((x: any) => x && typeof x.id === 'string' && day(x.date) && time(x.start) &&
      time(x.end) && typeof x.dayOff === 'boolean' && typeof x.endsNextDay === 'boolean' && x.cancelled === false)) return undefined;
  return {
    weekStart: w.weekStart, today: raw.today, stale: raw.syncMeta?.stale !== false,
    work: w.work.map((x: any) => ({ id: x.id, start: x.start, end: x.end ?? undefined, breakMinutes: x.breakMinutes, updatedAt: stamp(x.updatedAt) ? x.updatedAt : undefined,
      note: typeof x.note === 'string' ? x.note : undefined, source: typeof x.source === 'string' ? x.source : undefined })),
    plans: w.plans.map((x: any) => ({ id: x.id, date: x.date, start: x.start, end: x.end,
      dayOff: x.dayOff, endsNextDay: x.endsNextDay, updatedAt: stamp(x.updatedAt) ? x.updatedAt : undefined,
      note: typeof x.note === 'string' ? x.note : undefined })),
  };
}

/** The existing notification RPC can be refreshed independently of the dashboard. */
export async function readNotifications(cfg: CloudConfig, s: ReadSession, fetcher: typeof fetch = (...a) => fetch(...a)) {
  const version = s.info.permission_version;
  if (typeof version !== 'number' || !Number.isSafeInteger(version) ||
      !(s.info.is_owner === true || s.info.grants?.includes('menu.view'))) return undefined;
  const feed = await rpc(cfg, s, 'nohut_notifications_list', {
    p_device_id: s.deviceId, p_client: s.client, p_permission_version: version, p_limit: 50,
  }, fetcher).catch(() => null);
  return toNotificationFeed(feed);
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
  let month: Snapshot['month'];
  let financeAsOf: string | undefined;
  const financeVersion = s.info.permission_version;
  if (s.client === 'yonetici' && s.info.grants?.includes('finance.view') &&
      typeof financeVersion === 'number' && Number.isSafeInteger(financeVersion) && financeVersion > 0) {
    const monthKey = istanbulMonth(now);
    const finance = await rpc(cfg, s, 'nohut_finance_month_view', {
      p_device_id: s.deviceId, p_client: s.client, p_permission_version: financeVersion, p_month: monthKey,
    }, fetcher).catch(() => null);
    if (finance?.status === 'ok') {
      month = toFinanceMonth(finance.view, monthKey);
      const meta = finance.syncMeta;
      if (month && meta && typeof meta === 'object' && 'updatedAt' in meta &&
          typeof meta.updatedAt === 'string' && Number.isFinite(Date.parse(meta.updatedAt))) financeAsOf = meta.updatedAt;
    }
  }
  let ownWorkWeek: Snapshot['ownWorkWeek'];
  const employeeId = s.info.employee_id;
  const permissionVersion = s.info.permission_version;
  const notifications = await readNotifications(cfg, s, fetcher);
  if (s.client === 'personel' && typeof employeeId === 'number' &&
      typeof permissionVersion === 'number' && Number.isInteger(permissionVersion) &&
      s.info.grants?.includes('shifts.self')) {
    const work = await rpc(cfg, s, 'nohut_workforce_own_week', {
      p_device_id: s.deviceId, p_client: s.client, p_permission_version: permissionVersion,
      p_week_start: null,
    }, fetcher).catch(() => null);
    ownWorkWeek = toOwnWorkWeek(work, employeeId);
  }
  return {
    // The current staff/overview contract supplies no verified common source watermark.
    asOf: '',
    fetchedAt: now.toISOString(),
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
    ...(month ? { month } : {}),
    ...(financeAsOf ? { financeAsOf } : {}),
    ...(notifications ? { notifications } : {}),
    ...(ownWorkWeek ? { ownWorkWeek } : {}),
  };
}
