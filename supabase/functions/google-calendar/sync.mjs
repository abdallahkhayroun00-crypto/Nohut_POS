// Vardiya <-> one Google calendar named "Nohut" (owner 2026-12-26). Pure logic,
// no secrets and no Deno: index.ts gives it the settings, fetch and the database.
//
// Every turn reads the plans of the person and the whole calendar from today
// on, and compares both with [map]: what they looked like when they last
// agreed (fp). Changed on one side = that side counts. Changed on both = the
// plan in Nohut counts. Nothing is ever deleted because a read failed.

export const SCOPE = 'https://www.googleapis.com/auth/calendar.app.created';
const API = 'https://www.googleapis.com/calendar/v3';
const ZONE = 'Europe/Istanbul';
const HOUR = 3_600_000;
const DAYS = 180; // how far ahead
const REPEAT_DAYS = 56; // a repeating event becomes Vardiya for 8 weeks ahead, as in the app
const MAX_WRITES = 60; // per turn; the rest follows a minute later
export const TITLE = 'Vardiya · Nohut Falafel', TITLE_OFF = 'İzin · Nohut Falafel';

export class GoogleError extends Error {
  constructor(status, reason = '') { super(`google_${status}${reason ? `_${reason}` : ''}`); this.status = status; this.reason = reason; }
}

/// Google's sign-in server and calendar API.
export function createGoogle({ clientId, clientSecret, redirectUri }, { fetchImpl = fetch, timeoutMs = 9000 } = {}) {
  async function send(url, init) {
    let res, body;
    try {
      res = await fetchImpl(url, { ...init, redirect: 'error', signal: AbortSignal.timeout(timeoutMs) });
      body = res.status === 204 ? null : await res.json().catch(() => null);
    } catch { throw new GoogleError(0, 'network'); }
    if (!res.ok) {
      const why = typeof body?.error === 'string' ? body.error : body?.error?.errors?.[0]?.reason;
      throw new GoogleError(res.status, String(why ?? '').replace(/[^A-Za-z_]/g, '').slice(0, 40));
    }
    return body;
  }
  const form = (path, fields) => send(`https://oauth2.googleapis.com/${path}`, {
    method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams(fields).toString() });
  const id = { client_id: clientId, client_secret: clientSecret };
  return {
    consentUrl: (state) => `https://accounts.google.com/o/oauth2/v2/auth?${new URLSearchParams({
      client_id: clientId, redirect_uri: redirectUri, response_type: 'code', scope: SCOPE, state,
      access_type: 'offline', prompt: 'consent' })}`,
    exchange: (code) => form('token', { ...id, code, redirect_uri: redirectUri, grant_type: 'authorization_code' }),
    refresh: (token) => form('token', { ...id, refresh_token: token, grant_type: 'refresh_token' }),
    revoke: (token) => form('revoke', { token }),
    calendar(accessToken) {
      const call = (method, path, body) => send(`${API}${path}`, { method,
        headers: { Authorization: `Bearer ${accessToken}`, ...(body && { 'Content-Type': 'application/json' }) },
        ...(body && { body: JSON.stringify(body) }) });
      const at = (cal, event) => `/calendars/${encodeURIComponent(cal)}/events${event ? `/${encodeURIComponent(event)}` : ''}`;
      return {
        make: () => call('POST', '/calendars', { summary: 'Nohut', timeZone: ZONE, description: 'Nohut Falafel · Vardiya' }),
        read: (cal) => call('GET', `/calendars/${encodeURIComponent(cal)}`),
        async list(cal, timeMin, timeMax) {
          const out = [];
          let pageToken;
          do {
            const q = new URLSearchParams({ singleEvents: 'true', maxResults: '2500', timeMin, timeMax, ...(pageToken && { pageToken }) });
            const page = await call('GET', `${at(cal)}?${q}`);
            if (!Array.isArray(page?.items)) throw new GoogleError(200, 'body');
            out.push(...page.items);
            pageToken = page.nextPageToken;
          } while (pageToken && out.length < 10_000);
          if (pageToken) throw new GoogleError(200, 'too_many');
          return out;
        },
        get: (cal, event) => call('GET', at(cal, event)),
        insert: (cal, body) => call('POST', at(cal), body),
        patch: (cal, event, body) => call('PATCH', at(cal, event), body),
        remove: (cal, event) => call('DELETE', at(cal, event)),
      };
    },
  };
}

const addDays = (day, n) => new Date(Date.parse(`${day}T00:00:00Z`) + n * 24 * HOUR).toISOString().slice(0, 10);
const wall = (ms) => new Date(ms + 3 * HOUR).toISOString(); // Istanbul, UTC+3 all year
const cut = (s, n) => String(s ?? '').replaceAll('\0', '').trim().slice(0, n).toWellFormed();
// Google's own editor stores a description as HTML.
const plain = (s) => cut(String(s ?? '').replace(/<br\s*\/?>|<\/p>|<\/div>|<\/li>/gi, '\n').replace(/<[^>]*>/g, '')
  .replace(/&nbsp;/g, ' ').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, '&')
  .replace(/[ \t]+/g, ' ').replace(/ ?\n ?/g, '\n').replace(/\n{2,}/g, '\n'), 200);

export const fpOf = (p) => [p.date, p.dayOff ? '00:00' : p.start, p.dayOff ? '00:00' : p.end, p.dayOff ? 1 : 0, plain(p.note), ...(p.why ? ['!'] : [])].join('|');

const hex = async (s) => [...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)))]
  .map((b) => b.toString(16).padStart(2, '0')).join('');
/// Same plan, same event id: an insert that got lost can be repeated safely.
export const eventIdOf = async (planId) => `nohut${(await hex(planId))}`.replace(/[^a-v0-9]/g, '').slice(0, 60);
/// Same change, same command id.
export async function requestIdOf(...parts) {
  const h = await hex(parts.join('\n'));
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-4${h.slice(13, 16)}-8${h.slice(17, 20)}-${h.slice(20, 32)}`;
}

/// The plan an event stands for, or {why} when it can't be a Vardiya.
export function planOf(e) {
  const title = cut(e.summary, 200);
  const note = plain([[TITLE, TITLE_OFF].includes(title) ? '' : title, plain(e.description)].filter(Boolean).join('\n'));
  if (e.start?.date) {
    const plan = { date: e.start.date, start: '00:00', end: '00:00', dayOff: true, note };
    return addDays(e.start.date, 1) === e.end?.date ? plan : { ...plan, why: 'days' };
  }
  const a = Date.parse(e.start?.dateTime ?? ''), b = Date.parse(e.end?.dateTime ?? '');
  if (!Number.isFinite(a) || !Number.isFinite(b)) return { why: 'time' };
  const plan = { date: wall(a).slice(0, 10), start: wall(a).slice(11, 16), end: wall(b).slice(11, 16), dayOff: false, note };
  const minutes = Math.floor(b / 60_000) - Math.floor(a / 60_000);
  return minutes < 1 || minutes > 1439 ? { ...plan, why: 'length' } : plan;
}

export function eventOf(p) {
  // null clears the other kind of time when an event changes from one to the other.
  const at = (date, time) => (p.dayOff ? { date, dateTime: null, timeZone: null } : { dateTime: `${date}T${time}:00+03:00`, timeZone: ZONE, date: null });
  const nextDay = p.dayOff || p.end <= p.start;
  return {
    summary: p.dayOff ? TITLE_OFF : TITLE, description: plain(p.note),
    start: at(p.date, p.start), end: at(nextDay ? addDays(p.date, 1) : p.date, p.end),
  };
}

/// Plans with the writes on top that wait for Nohut POS, as the phone shows
/// them (work_overlay.dart): same ids, same versions.
export function effectivePlans(plans, writes) {
  const out = new Map(plans.map((p) => [p.id, { ...p }]));
  for (const w of writes) {
    const p = w.payload ?? {}, action = String(p.action);
    const old = out.get(p.id);
    if (p.id && (!old || Date.parse(old.updatedAt) >= Date.parse(w.issuedAt))) continue;
    if (action.endsWith('plan_cancel')) Object.assign(old, { cancelled: true, updatedAt: w.issuedAt });
    if (!action.endsWith('plan_save')) continue;
    const values = { start: p.dayOff ? '00:00' : p.start, end: p.dayOff ? '00:00' : p.end, dayOff: p.dayOff === true, note: p.note ?? '', updatedAt: w.issuedAt };
    if (old) { Object.assign(old, values, { date: p.date }); continue; }
    for (let n = 0; n <= (p.repeatWeeks ?? 0); n++) {
      const id = `vp_${w.requestId}_${n}`;
      if (!out.has(id)) out.set(id, { id, cancelled: false, date: addDays(p.date, 7 * n), ...values });
    }
  }
  return out;
}

/// One person's turn. [cal] is createGoogle().calendar(); take(event, request,
/// payload, fp) hands a change to the database. Returns what to store.
export async function syncOne({ link, cal, take }) {
  const { today, calendar } = link;
  const last = addDays(today, DAYS);
  const plans = effectivePlans(link.plans, link.writes);
  const map = new Map(link.map.map((m) => [m.plan, { ...m }])), byEvent = new Map(link.map.map((m) => [m.event, m.plan]));
  const saved = new Map(), gone = new Set(), problems = [];
  let writes = 0, signedOut = false;
  const room = () => writes < MAX_WRITES;
  const agree = (plan, event, fp) => {
    const m = { plan, event, fp };
    map.set(plan, m); byEvent.set(event, plan); saved.set(plan, m); gone.delete(plan);
  };
  const drop = (plan) => { byEvent.delete(map.get(plan)?.event); map.delete(plan); saved.delete(plan); gone.add(plan); };
  const problem = (why, p) => { if (problems.length < 10) problems.push({ why, date: p.date ?? null, title: cut(p.note, 60) }); };
  const missing = (e) => e instanceof GoogleError && (e.status === 404 || e.status === 410);

  const events = new Map((await cal.list(calendar, `${today}T00:00:00+03:00`, `${last}T00:00:00+03:00`))
    .filter((e) => e?.id && e.status !== 'cancelled').map((e) => [e.id, e]));
  for (const { id, cancelled } of plans.values()) { // inserted earlier, but the answer got lost
    const event = await eventIdOf(id);
    if (!cancelled && !map.has(id) && events.has(event) && !byEvent.has(event)) { map.set(id, { plan: id, event, fp: null }); byEvent.set(event, id); }
  }
  for (const m of [...map.values()]) { // not in the list: deleted, or moved out of these days
    if (events.has(m.event) || !m.fp || m.fp.slice(0, 10) < today || m.fp.slice(0, 10) >= last) continue;
    try {
      const e = await cal.get(calendar, m.event);
      if (e?.id && e.status !== 'cancelled') events.set(m.event, e);
    } catch (e) { if (!missing(e)) throw e; }
  }

  async function give(event, payload, fp, request) {
    if (signedOut) return false;
    const r = await take(event, request ?? await requestIdOf(calendar, event, payload.id, payload.expectedUpdatedAt, fp ?? 'cancel'), payload, fp);
    writes++;
    if (r === 'signed_out') signedOut = true;
    return r === 'accepted' || r === 'duplicate';
  }

  // Google -> Nohut
  for (const e of events.values()) {
    if (!room()) break;
    const p = planOf(e), planId = byEvent.get(e.id);
    if (planId === undefined) {
      if (!p.date) { problem(p.why, p); continue; }
      if (p.date < today || p.date >= last || (e.recurringEventId && p.date >= addDays(today, REPEAT_DAYS))) continue;
      if (p.why) { problem(p.why, p); continue; }
      const fp = fpOf(p);
      let request = await requestIdOf(calendar, e.id, fp), id = `vp_${request}_0`;
      while (plans.get(id)?.cancelled) { // deleted once, brought back in Google
        request = await requestIdOf(calendar, e.id, fp, id);
        id = `vp_${request}_0`;
      }
      if (plans.has(id) || await give(e.id, { action: 'plan_save', date: p.date, start: p.start, end: p.end, dayOff: p.dayOff, note: p.note,
        repeatWeeks: 0, confirmOverlap: true }, fp, request)) {
        agree(id, e.id, fp);
        if (!plans.has(id)) plans.set(id, { id, ...p, cancelled: false, fresh: true });
        // Our title and the note in its place; the person's text is kept in it.
        if (e.summary !== eventOf(p).summary) { await cal.patch(calendar, e.id, eventOf(p)); writes++; }
      }
      continue;
    }
    const m = map.get(planId), plan = plans.get(planId), fp = p.date ? fpOf(p) : '';
    if (!plan) {
      // Refused by Nohut POS: said on the phone. Changed since then = a new try.
      const why = link.failed.find((f) => f.plan === planId);
      if (why && fp && fp !== m.fp && !p.why && p.date >= today) { drop(planId); continue; }
      if (why) problem('refused', { ...p, note: why.why || p.note });
      continue;
    }
    if (fp === fpOf(plan)) { if (m.fp !== fp && !plan.cancelled) agree(planId, e.id, fp); continue; }
    if (!m.fp || fp === m.fp || fpOf(plan) !== m.fp || plan.cancelled || p.why || p.date < today || plan.date < today) continue;
    if (await give(e.id, { action: 'plan_save', id: planId, expectedUpdatedAt: plan.updatedAt, date: p.date, start: p.start, end: p.end,
      dayOff: p.dayOff, note: p.note, confirmOverlap: true }, fp)) {
      Object.assign(plan, p, { why: undefined });
      agree(planId, e.id, fp);
      if (e.summary !== eventOf(p).summary) { await cal.patch(calendar, e.id, eventOf(p)); writes++; }
    }
  }
  // Deleted in Google
  for (const m of [...map.values()]) {
    const plan = plans.get(m.plan);
    if (events.has(m.event) || !room()) continue;
    if (!plan) { if (link.failed.some((f) => f.plan === m.plan)) drop(m.plan); continue; }
    if (!m.fp || plan.cancelled || plan.fresh || plan.date < today || plan.date >= last || m.fp.slice(0, 10) < today) continue;
    if (fpOf(plan) !== m.fp) { map.set(m.plan, { ...m, fp: null }); continue; } // changed here meanwhile: comes back
    if (await give(m.event, { action: 'plan_cancel', id: m.plan, expectedUpdatedAt: plan.updatedAt }, null)) {
      plan.cancelled = true;
      drop(m.plan);
    }
  }
  async function put(plan, event) {
    const own = await eventIdOf(plan.id), body = eventOf(plan);
    if (event) {
      try { await cal.patch(calendar, event, { ...body, status: 'confirmed' }); return event; } catch (e) { if (!missing(e)) throw e; }
    }
    try { await cal.insert(calendar, { id: own, ...body }); } catch (e) {
      if (e.status !== 409) throw e;
      await cal.patch(calendar, own, { ...body, status: 'confirmed' }); // was there once
    }
    return own;
  }
  // Nohut -> Google
  for (const plan of plans.values()) {
    if (!room()) break;
    const m = map.get(plan.id), fp = fpOf(plan);
    if (plan.date < today && (!m || !events.has(m.event)) || plan.date >= last) continue;
    if (plan.cancelled) {
      if (!m) continue;
      if (events.has(m.event)) {
        writes++;
        try { await cal.remove(calendar, m.event); } catch (e) { if (!missing(e)) throw e; }
      }
      drop(plan.id);
    } else if (!m) {
      writes++;
      agree(plan.id, await put(plan), fp);
    } else if (!signedOut && (m.fp === null || fp !== m.fp || events.has(m.event) && fpOf(planOf(events.get(m.event))) !== fp && !plan.fresh)) {
      writes++;
      agree(plan.id, await put(plan, m.event), fp);
    }
  }
  if (signedOut) problems.unshift({ why: 'signed_out', date: null, title: '' });
  return { map: [...saved.values()], gone: [...gone], problems };
}

/// Everybody whose turn it is.
export async function runAll({ key, rpc, google }) {
  const begin = await rpc('nohut_gcal_begin', { p_key: key });
  if (!begin.ok || begin.body?.status !== 'ok') return { status: begin.ok ? 503 : 403, errors: [] };
  const errors = [];
  await Promise.all(begin.body.links.map(async (link) => {
    let result;
    try {
      if (link.state === 'leaving') {
        // Already withdrawn at Google counts as done.
        await google.revoke(link.refreshToken).catch((e) => { if (e.status !== 400) throw e; });
        result = { state: 'off' };
      } else {
        const token = await google.refresh(link.refreshToken).catch((e) => { throw e.reason === 'invalid_grant' ? new Error('reconnect') : e; });
        result = await syncOne({ link, cal: google.calendar(token.access_token),
          take: async (event, request, payload, fp) => {
            const r = await rpc('nohut_gcal_take', { p_user: link.user, p_event: event, p_request: request, p_payload: payload, p_fp: fp });
            if (!r.ok) throw new Error('take');
            return r.body?.status;
          } });
      }
    } catch (e) {
      const why = e instanceof GoogleError || ['reconnect', 'take'].includes(e.message) ? e.message : 'failed';
      errors.push(why);
      result = why === 'reconnect' ? { state: 'reconnect', error: why } : { error: why };
      if (e.status === 404 || e.status === 410) {
        // Only the calendar itself, asked once more, may end the link.
        try {
          const token = await google.refresh(link.refreshToken);
          await google.calendar(token.access_token).read(link.calendar);
        } catch (again) { if (again.status === 404 || again.status === 410) result = { state: 'calendar_gone', error: 'calendar_gone' }; }
      }
    }
    await rpc('nohut_gcal_store', { p_user: link.user, p_busy: link.busy, p_result: result });
  }));
  return { status: 200, errors };
}

/// The person comes back from Google. Returns the word the end page shows.
export async function finishLink({ query, rpc, google }) {
  const state = query.get('state') ?? '';
  if (!/^[0-9a-f]{64}$/.test(state)) return 'eski';
  const ticket = await rpc('nohut_gcal_ticket', { p_state: state, p_use: true });
  if (!ticket.ok) return 'hata';
  if (ticket.body?.status !== 'ok') return 'eski';
  const code = query.get('code');
  if (!code) return 'izin';
  try {
    const token = await google.exchange(code);
    if (!String(token.scope ?? '').split(' ').includes(SCOPE) || !token.refresh_token) return 'izin';
    const cal = google.calendar(token.access_token);
    let id = ticket.body.calendar;
    if (id) { // the same person again: the calendar of before, if it is still theirs
      try { await cal.read(id); } catch (e) { if (![403, 404, 410].includes(e.status)) throw e; id = null; }
    }
    id ??= (await cal.make()).id;
    const saved = await rpc('nohut_gcal_link', { p_user: ticket.body.user, p_calendar: id, p_refresh_token: token.refresh_token });
    return saved.ok ? 'tamam' : 'hata';
  } catch { return 'hata'; }
}
