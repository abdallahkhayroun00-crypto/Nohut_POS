// Synthetic: a pretend Google and a pretend Nohut that applies the commands.
import test from 'node:test';
import assert from 'node:assert/strict';
import { createGoogle, effectivePlans, eventIdOf, eventOf, finishLink, fpOf, GoogleError, planOf, runAll, SCOPE, syncOne, TITLE, TITLE_OFF } from './sync.mjs';

const today = '2026-12-28';
const at = (date, time) => ({ dateTime: `${date}T${time}:00+03:00` });
const event = (id, date, start, end, more = {}) => ({ id, status: 'confirmed', summary: 'Vardiya', start: at(date, start), end: at(date, end), ...more });

/// [plans] as in the database; [events] as in Google. turn() runs one minute.
function world({ plans = [], events = [], pos = true } = {}) {
  const w = { plans: new Map(plans.map((p) => [p.id, { dayOff: false, note: '', cancelled: false, updatedAt: '2026-12-27T10:00:00.000001Z', ...p }])),
    events: new Map(events.map((e) => [e.id, e])), map: new Map(), writes: [], failed: [], takes: [], calls: [], answer: 'accepted', clock: 0, fail: {} };
  const nope = (s) => { throw new GoogleError(s); };
  const call = (name, id) => { w.calls.push(`${name} ${id ?? ''}`.trim()); if (w.fail[name]) nope(w.fail[name]); };
  w.cal = {
    async list(_, from, to) { call('list'); return [...w.events.values()].filter((e) => e.status !== 'cancelled'
      && Date.parse(e.end.dateTime ?? `${e.end.date}T00:00:00+03:00`) > Date.parse(from) && Date.parse(e.start.dateTime ?? `${e.start.date}T00:00:00+03:00`) < Date.parse(to)); },
    async get(_, id) { call('get', id); return w.events.get(id) ?? nope(404); },
    async insert(_, b) { call('insert', b.id); if (w.events.has(b.id)) nope(409); w.events.set(b.id, { status: 'confirmed', ...b }); },
    async patch(_, id, b) { call('patch', id); w.events.set(id, { ...(w.events.get(id) ?? nope(404)), ...b }); },
    async remove(_, id) { call('remove', id); const e = w.events.get(id); if (!e || e.status === 'cancelled') nope(410); w.events.set(id, { ...e, status: 'cancelled' }); },
  };
  w.apply = () => { // Nohut POS takes what waits
    for (const x of w.writes.splice(0)) {
      const p = x.payload, id = p.id ?? `vp_${x.requestId}_0`;
      if (p.id) assert.equal(w.plans.get(id).updatedAt, p.expectedUpdatedAt, 'version');
      w.plans.set(id, { ...w.plans.get(id), id, updatedAt: `2026-12-28T12:00:${String(++w.clock).padStart(2, '0')}.000000Z`,
        ...(p.action === 'plan_cancel' ? { cancelled: true } : { date: p.date, start: p.start, end: p.end, dayOff: p.dayOff, note: p.note, cancelled: false }) });
    }
  };
  w.turn = async () => {
    const r = await syncOne({ cal: w.cal,
      link: { today, calendar: 'cal', map: [...w.map.values()], plans: [...w.plans.values()].map((p) => ({ ...p })), writes: w.writes, failed: w.failed },
      take: async (ev, request, payload, fp) => {
        w.takes.push(payload);
        if (w.answer !== 'accepted') return w.answer;
        w.writes = [...w.writes, { requestId: request, issuedAt: `2026-12-28T11:00:${String(++w.clock).padStart(2, '0')}.000000Z`, payload }];
        return 'accepted';
      } });
    r.gone.forEach((p) => w.map.delete(p));
    r.map.forEach((m) => w.map.set(m.plan, m));
    if (pos) w.apply();
    return r;
  };
  w.quiet = async () => { w.calls = []; w.takes = []; await w.turn(); assert.deepEqual(w.calls, ['list']); assert.deepEqual(w.takes, []); };
  w.live = () => [...w.events.values()].filter((e) => e.status !== 'cancelled');
  w.open = () => [...w.plans.values()].filter((p) => !p.cancelled);
  return w;
}
const p1 = { id: 'p1', date: '2026-12-29', start: '10:30', end: '16:30' };

test('plans go to Google once, and a second turn is quiet', async () => {
  const w = world({ plans: [p1, { id: 'n', date: '2026-12-30', start: '18:00', end: '02:00', note: 'Kasa' },
    { id: 'o', date: '2026-12-31', start: '00:00', end: '00:00', dayOff: true }, { id: 'x', date: today, start: '10:00', end: '11:00', cancelled: true },
    { id: 'old', date: '2026-12-27', start: '10:00', end: '11:00' }] });
  await w.turn();
  const [a, n, o] = w.live();
  assert.equal(w.live().length, 3);
  assert.deepEqual([a.summary, a.start.dateTime, a.end.dateTime], [TITLE, '2026-12-29T10:30:00+03:00', '2026-12-29T16:30:00+03:00']);
  assert.deepEqual([n.end.dateTime, n.description], ['2026-12-31T02:00:00+03:00', 'Kasa']);
  assert.deepEqual([o.summary, o.start.date, o.end.date], [TITLE_OFF, '2026-12-31', '2027-01-01']);
  await w.quiet();
});

test('added in Google: one Vardiya, the text becomes the note, no echo', async () => {
  for (const pos of [true, false]) {
    const w = world({ pos, events: [event('g1', '2026-12-29', '12:00', '20:00', { summary: 'İş', description: 'erken <b>gel</b><br>anahtar' })] });
    await w.turn();
    assert.equal(w.takes.length, 1);
    assert.deepEqual({ ...w.takes[0] }, { action: 'plan_save', date: '2026-12-29', start: '12:00', end: '20:00', dayOff: false, note: 'İş\nerken gel\nanahtar', repeatWeeks: 0, confirmOverlap: true });
    assert.equal(w.events.get('g1').summary, TITLE);
    await w.quiet();
    await w.quiet();
    w.apply();
    await w.quiet();
    assert.equal(w.open().length, 1);
    assert.equal(w.live().length, 1);
  }
});

test('moved in Google: the same Vardiya changes', async () => {
  for (const pos of [true, false]) {
    const w = world({ pos, plans: [p1] });
    await w.turn();
    const [e] = w.live();
    w.events.set(e.id, { ...e, start: at('2027-01-02', '11:00'), end: at('2027-01-02', '15:00') });
    await w.turn();
    assert.deepEqual([w.takes.length, w.takes[0].id, w.takes[0].date, w.takes[0].start], [1, 'p1', '2027-01-02', '11:00']);
    await w.quiet();
    // Again before Nohut POS has taken the first one.
    w.events.set(e.id, { ...w.events.get(e.id), end: at('2027-01-02', '16:00') });
    await w.turn();
    assert.equal(w.takes[0].end, '16:00');
    await w.quiet();
  }
});

test('deleted in Google: cancelled here; brought back in Google: a new Vardiya', async () => {
  const w = world({ plans: [p1] });
  await w.turn();
  const [e] = w.live();
  w.events.set(e.id, { ...e, status: 'cancelled' });
  await w.turn();
  assert.equal(w.takes[0].action, 'plan_cancel');
  assert.equal(w.open().length, 0);
  await w.quiet();
  w.events.set(e.id, { ...e, status: 'confirmed' });
  await w.turn();
  assert.equal(w.open().length, 1);
  assert.equal(w.live().length, 1);
  await w.quiet();
});

test('changed and cancelled in Nohut: Google follows', async () => {
  const w = world({ plans: [p1] });
  await w.turn();
  Object.assign(w.plans.get('p1'), { start: '12:00', updatedAt: '2026-12-28T09:00:00.000000Z' });
  await w.turn();
  assert.equal(w.live()[0].start.dateTime, '2026-12-29T12:00:00+03:00');
  await w.quiet();
  w.plans.get('p1').cancelled = true;
  await w.turn();
  assert.equal(w.live().length, 0);
  await w.quiet();
});

test('changed on both sides: Nohut counts, also against a delete in Google', async () => {
  const w = world({ plans: [p1, { ...p1, id: 'p2', date: '2026-12-30' }] });
  await w.turn();
  const [a, b] = w.live();
  w.events.set(a.id, { ...a, start: at('2026-12-29', '09:00') });
  w.events.set(b.id, { ...b, status: 'cancelled' });
  w.plans.get('p1').start = '12:00'; w.plans.get('p2').start = '13:00';
  await w.turn();
  assert.deepEqual(w.takes, []);
  assert.deepEqual(w.live().map((e) => e.start.dateTime.slice(11, 16)), ['12:00', '13:00']);
  await w.quiet();
});

test('what cannot be a Vardiya is said, and a wrong edit goes back', async () => {
  const w = world({ plans: [p1, { id: 'o', date: '2026-12-31', start: '00:00', end: '00:00', dayOff: true }] });
  await w.turn();
  const day = w.live().find((e) => e.start.date);
  w.events.set(day.id, { ...day, end: { date: '2027-01-05' } });
  w.events.set('trip', { id: 'trip', status: 'confirmed', summary: 'Tatil', start: { date: '2027-01-11' }, end: { date: '2027-02-15' } });
  w.events.set('zero', event('zero', '2026-12-30', '10:00', '10:00'));
  w.events.set('past', event('past', '2026-12-20', '10:00', '12:00'));
  const r = await w.turn();
  assert.deepEqual(r.problems.map((p) => [p.why, p.date]), [['days', '2027-01-11'], ['length', '2026-12-30']]);
  assert.deepEqual(w.takes, []);
  assert.equal(w.events.get(day.id).end.date, '2027-01-01');
  assert.ok(w.events.get('trip'));
});

test('a repeating event gives the next 8 weeks only', async () => {
  const weeks = [0, 1, 7, 8, 9].map((n) => { const d = new Date(Date.parse('2026-12-29') + n * 7 * 864e5).toISOString().slice(0, 10);
    return event(`r_${n}`, d, '10:00', '18:00', { recurringEventId: 'r' }); });
  const w = world({ events: weeks });
  await w.turn();
  assert.equal(w.open().length, 3);
});

test('signed out everywhere: Google changes wait, nothing is undone', async () => {
  const w = world({ plans: [p1, { ...p1, id: 'p2', date: '2026-12-30' }] });
  await w.turn();
  const [a, b] = w.live();
  w.events.set(a.id, { ...a, start: at('2026-12-29', '09:00') });
  w.events.set(b.id, { ...b, status: 'cancelled' });
  w.answer = 'signed_out';
  const r = await w.turn();
  assert.equal(r.problems[0].why, 'signed_out');
  assert.equal(w.events.get(a.id).start.dateTime.slice(11, 16), '09:00');
  assert.equal(w.events.get(b.id).status, 'cancelled');
  w.answer = 'accepted';
  await w.turn();
  assert.deepEqual(w.open().map((p) => p.start), ['09:00']);
});

test('refused by Nohut POS: said, kept in Google, tried again after a change', async () => {
  const w = world({ pos: false, events: [event('g1', '2026-12-29', '12:00', '20:00')] });
  await w.turn();
  const plan = `vp_${w.writes[0].requestId}_0`;
  w.writes = []; w.failed = [{ plan, why: 'Tarih çok ileri' }];
  const r = await w.turn();
  assert.deepEqual([r.problems[0].why, r.problems[0].title], ['refused', 'Tarih çok ileri']);
  assert.equal(w.live().length, 1);
  w.events.set('g1', { ...w.events.get('g1'), start: at('2026-12-29', '13:00') });
  await w.turn(); await w.turn();
  assert.equal(w.writes[0].payload.start, '13:00');
  assert.notEqual(`vp_${w.writes[0].requestId}_0`, plan);
});

test('a lost answer never makes a second event', async () => {
  const w = world({ plans: [p1] });
  await w.turn();
  w.map.clear();
  await w.quiet();
  assert.equal(w.map.size, 1);
  assert.equal(w.live()[0].id, await eventIdOf('p1'));
  // Linked again: everything is compared anew, and a missing one comes back.
  w.map.set('p1', { ...w.map.get('p1'), fp: null });
  w.events.delete(w.live()[0].id);
  await w.turn();
  assert.equal(w.live().length, 1);
  assert.deepEqual(w.takes, []);
});

test('a failed read or a move out of sight deletes nothing', async () => {
  const w = world({ plans: [p1] });
  await w.turn();
  const [e] = w.live();
  w.events.set(e.id, { ...e, start: at('2026-12-10', '09:00'), end: at('2026-12-10', '10:00') });
  await w.turn();
  assert.deepEqual(w.takes, []);
  assert.equal(w.events.get(e.id).start.dateTime.slice(0, 10), '2026-12-29');
  w.events.delete(e.id);
  w.fail.get = 500;
  await assert.rejects(w.turn());
  assert.deepEqual(w.takes, []);
});

test('at most 60 writes a turn, the rest next', async () => {
  const w = world({ plans: Array.from({ length: 70 }, (_, n) => ({ ...p1, id: `m${n}`, date: new Date(Date.parse(today) + n * 864e5).toISOString().slice(0, 10) })) });
  await w.turn();
  assert.equal(w.live().length, 60);
  await w.turn();
  assert.equal(w.live().length, 70);
  await w.quiet();
});

test('plans and events read the same both ways', () => {
  for (const p of [{ ...p1, dayOff: false, note: 'a & b' }, { date: '2026-12-31', start: '18:00', end: '02:00', dayOff: false, note: '' }, { date: '2027-01-01', start: '00:00', end: '00:00', dayOff: true, note: 'x' }]) {
    assert.equal(fpOf(planOf(eventOf(p))), fpOf(p));
  }
  assert.equal(planOf({ start: { dateTime: '2026-12-29T22:30:00Z' }, end: { dateTime: '2026-12-30T02:00:00Z' } }).date, '2026-12-30');
  const plans = effectivePlans([{ id: 'a', updatedAt: '2026-12-28T10:00:00Z', cancelled: false }],
    [{ requestId: 'q', issuedAt: '2026-12-28T09:00:00Z', payload: { action: 'plan_cancel', id: 'a' } },
      { requestId: 'r', issuedAt: '2026-12-28T11:00:00Z', payload: { action: 'staff_plan_save', date: '2026-12-29', start: '10:00', end: '11:00', repeatWeeks: 1 } }]);
  assert.equal(plans.get('a').cancelled, false);
  assert.equal(plans.get('vp_r_1').date, '2027-01-05');
});

const google = (over = {}) => ({ refresh: async () => ({ access_token: 'at' }), revoke: async () => null,
  exchange: async () => ({ access_token: 'at', refresh_token: 'rt', scope: SCOPE }),
  calendar: () => ({ list: async () => [], read: async () => ({}), make: async () => ({ id: 'new' }) }), ...over });

test('runAll: withdrawn access, a deleted calendar, leaving and a plain fault', async () => {
  const link = (user, more) => ({ user, busy: 'b', state: 'on', refreshToken: 'rt', calendar: 'c', today, map: [], plans: [], writes: [], failed: [], ...more });
  const run = async (g, l) => {
    let stored;
    const rpc = async (fn, args) => { if (fn === 'nohut_gcal_store') stored = args.p_result; return { ok: true, body: { status: 'ok', links: [l] } }; };
    const out = await runAll({ key: 'k', rpc, google: g });
    assert.equal(out.status, 200);
    return stored;
  };
  const broken = (s) => ({ list: async () => { throw new GoogleError(s); }, read: async () => { throw new GoogleError(s); } });
  assert.equal((await run(google({ refresh: async () => { throw new GoogleError(400, 'invalid_grant'); } }), link('a'))).state, 'reconnect');
  assert.equal((await run(google({ calendar: () => broken(404) }), link('a'))).state, 'calendar_gone');
  assert.deepEqual(await run(google({ calendar: () => broken(500) }), link('a')), { error: 'google_500' });
  assert.deepEqual(await run(google({ revoke: async () => { throw new GoogleError(400, 'invalid_token'); } }), link('a', { state: 'leaving' })), { state: 'off' });
  assert.deepEqual(await run(google(), link('a')), { map: [], gone: [], problems: [] });
  assert.equal((await runAll({ key: 'k', rpc: async () => ({ ok: false }), google: google() })).status, 403);
});

test('finishLink: only a fresh ticket, the full permission, the calendar of before', async () => {
  const state = 'a'.repeat(64), q = (s) => new URLSearchParams(s);
  let linked;
  const rpc = (calendar = null, status = 'ok') => async (fn, args) => { if (fn === 'nohut_gcal_link') linked = args; return { ok: true, body: { status, user: 'u', calendar } }; };
  assert.equal(await finishLink({ query: q(`state=x&code=c`), rpc: rpc(), google: google() }), 'eski');
  assert.equal(await finishLink({ query: q(`state=${state}&code=c`), rpc: rpc(null, 'unknown'), google: google() }), 'eski');
  assert.equal(await finishLink({ query: q(`state=${state}&error=access_denied`), rpc: rpc(), google: google() }), 'izin');
  assert.equal(await finishLink({ query: q(`state=${state}&code=c`), rpc: rpc(), google: google({ exchange: async () => ({ access_token: 'a', refresh_token: 'r', scope: 'openid' }) }) }), 'izin');
  assert.equal(linked, undefined);
  assert.equal(await finishLink({ query: q(`state=${state}&code=c`), rpc: rpc(), google: google() }), 'tamam');
  assert.equal(linked.p_calendar, 'new');
  await finishLink({ query: q(`state=${state}&code=c`), rpc: rpc('old'), google: google() });
  assert.equal(linked.p_calendar, 'old');
  await finishLink({ query: q(`state=${state}&code=c`), rpc: rpc('old'), google: google({ calendar: () => ({ read: async () => { throw new GoogleError(404); }, make: async () => ({ id: 'new2' }) }) }) });
  assert.equal(linked.p_calendar, 'new2');
});

test('createGoogle: asks for our calendar only, and never shows a secret in an error', async () => {
  const seen = [];
  const g = createGoogle({ clientId: 'id', clientSecret: 'very-secret', redirectUri: 'https://x.test/cb' }, { fetchImpl: async (url, init) => {
    seen.push([url, init]);
    return url.includes('/token') ? Response.json({ error: 'invalid_grant', error_description: 'very-secret' }, { status: 400 })
      : Response.json({ items: [{ id: String(seen.length) }], ...(seen.length < 2 && { nextPageToken: 'n' }) });
  } });
  const url = new URL(g.consentUrl('s'));
  assert.deepEqual([url.searchParams.get('scope'), url.searchParams.get('access_type'), url.searchParams.get('prompt')], [SCOPE, 'offline', 'consent']);
  assert.ok(!url.href.includes('very-secret'));
  assert.equal((await g.calendar('at').list('c@x', 'a', 'b')).length, 2);
  assert.ok(seen[1][0].includes('pageToken=n') && seen[0][0].includes('c%40x'));
  await assert.rejects(g.refresh('rt'), (e) => e.message === 'google_400_invalid_grant');
});
