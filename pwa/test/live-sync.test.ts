import { describe, expect, it } from 'vitest';
import { LiveSync, liveLabel, type MarkReply } from '../src/shared/live-sync';

function harness(replies: Array<MarkReply | Error>) {
  const timers: Array<{ fn: () => void; ms: number }> = [];
  const changes: string[][] = [];
  let i = 0;
  let t = 1_000_000;
  const ls = new LiveSync({
    fetchMarks: async () => { const r = replies[Math.min(i++, replies.length - 1)]!; if (r instanceof Error) throw r; return r; },
    onChange: (topics) => { changes.push(topics); },
    now: () => t,
    setTimer: (fn, ms) => { const x = { fn, ms }; timers.push(x); return x; },
    clearTimer: (x) => { const k = timers.indexOf(x as never); if (k >= 0) timers.splice(k, 1); },
    intervalMs: 4000, maxBackoffMs: 60000,
  });
  const fire = async () => { const x = timers.shift()!; x.fn(); await new Promise((r) => setTimeout(r, 0)); return x.ms; };
  return { ls, changes, timers, fire, tick: (ms: number) => { t += ms; } };
}
const m = (ledger: string, sales = '0'): MarkReply => ({ marks: { ledger, sales }, lastSyncAt: '2026-12-06T10:00:00.000Z' });

describe('LiveSync', () => {
  it('first read is a baseline (no reload), later marker changes name only the changed topics', async () => {
    const h = harness([m('1:1'), m('1:1'), m('2:2'), m('2:2', '9')]);
    h.ls.start();
    await h.fire();
    expect(h.changes).toEqual([]);
    expect(h.ls.current.state).toBe('live');
    await h.fire(); expect(h.changes).toEqual([]);
    await h.fire(); expect(h.changes).toEqual([['ledger']]);
    await h.fire(); expect(h.changes).toEqual([['ledger'], ['sales']]);
  });

  it('backs off on failure, reports reconnecting, and reconciles everything once on recovery', async () => {
    const h = harness([m('1:1'), new Error('net'), new Error('net'), m('1:1')]);
    h.ls.start();
    expect(await h.fire()).toBe(0);            // baseline ok
    expect(await h.fire()).toBe(4000);         // fails (1)
    expect(h.ls.current).toMatchObject({ state: 'reconnecting', failures: 1 });
    expect(await h.fire()).toBe(8000);         // fails (2), backoff doubles
    expect(h.ls.current.failures).toBe(2);
    expect(await h.fire()).toBe(16000);        // recovers
    expect(h.ls.current).toMatchObject({ state: 'live', failures: 0 });
    expect(h.changes).toEqual([['*']]);
  });

  it('poke checks immediately; stop pauses and a restart re-baselines', async () => {
    const h = harness([m('1:1'), m('1:1'), m('3:3')]);
    h.ls.start(); await h.fire();
    h.ls.poke();
    expect(h.timers[0]!.ms).toBe(0);
    h.ls.stop();
    expect(h.ls.current.state).toBe('paused');
    expect(h.timers.length).toBe(0);
    h.ls.start(); await h.fire();
    expect(h.changes).toEqual([]);
  });

  it('labels never claim live data it does not have', () => {
    const base = { lastOkAt: Date.UTC(2026, 11, 6, 9, 0, 5), lastSyncAt: null, failures: 0 };
    expect(liveLabel({ ...base, state: 'live' }, base.lastOkAt + 1000).text).toBe('Canlı · son güncelleme 12:00:05');
    expect(liveLabel({ ...base, state: 'live' }, base.lastOkAt + 60000).level).toBe('warn');
    expect(liveLabel({ ...base, state: 'reconnecting', failures: 3 }, base.lastOkAt).level).toBe('off');
    expect(liveLabel({ lastOkAt: null, lastSyncAt: null, failures: 0, state: 'connecting' }, 0).text).toBe('Bağlanıyor…');
  });
});
