// Wiring for LiveSync: the authorized watermark read + the header indicator.
import { readConfig } from './cloud';
import type { ReadSession } from './cloud-read';
import { LiveSync, type LiveStatus, type MarkReply, liveLabel } from './live-sync';

let status: LiveStatus = { state: 'connecting', lastOkAt: null, lastSyncAt: null, failures: 0 };

/** Header chip; its text is updated in place so forms and scroll position are never reset. */
export function liveChip(): HTMLElement {
  const el = document.createElement('span');
  el.className = 'chip live-chip';
  el.setAttribute('role', 'status');
  paint(el);
  return el;
}

function paint(el: Element): void {
  const l = liveLabel(status, Date.now());
  el.className = `chip live-chip ${l.level === 'live' ? 'ok' : l.level === 'warn' ? 'warn' : 'off'}`;
  el.textContent = l.text;
}

export function repaintLiveChips(): void {
  document.querySelectorAll('.live-chip').forEach(paint);
}

export function watermarkReader(env: Record<string, string | undefined>, session: () => ReadSession | null,
    fetcher: typeof fetch = (...a) => fetch(...a)): () => Promise<MarkReply> {
  return async () => {
    const cfg = readConfig(env);
    const s = session();
    if (!cfg || !s) throw new Error('not_configured');
    const res = await fetcher(`${cfg.url}/rest/v1/rpc/nohut_sync_watermark`, {
      method: 'POST',
      headers: { apikey: cfg.publishableKey, Authorization: `Bearer ${s.accessToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ p_device_id: s.deviceId, p_client: s.client }),
    });
    if (!res.ok) throw new Error(`watermark_${res.status}`);
    const body = (await res.json()) as { status?: string; marks?: Record<string, unknown>; lastSyncAt?: unknown };
    if (body.status !== 'ok' || !body.marks || typeof body.marks !== 'object') throw new Error('watermark_refused');
    const marks: Record<string, string> = {};
    for (const [k, v] of Object.entries(body.marks)) if (typeof v === 'string') marks[k] = v;
    return { marks, lastSyncAt: typeof body.lastSyncAt === 'string' ? body.lastSyncAt : null };
  };
}

/** True while the person is typing or a dialog is open: a reload now would discard their input. */
export function interactionBusy(): boolean {
  const a = document.activeElement;
  const typing = a instanceof HTMLInputElement || a instanceof HTMLTextAreaElement || a instanceof HTMLSelectElement;
  return typing || document.querySelector('.sheet') !== null;
}

export function createLive(opts: { read: () => Promise<MarkReply>; reload: () => Promise<void> }): LiveSync {
  let pending = false;
  const flush = async () => {
    if (!pending || interactionBusy()) return;
    pending = false;
    await opts.reload();
  };
  const live = new LiveSync({
    fetchMarks: opts.read,
    onChange: async () => { pending = true; await flush(); },
    onStatus: (s) => { status = s; repaintLiveChips(); void flush(); },
  });
  // The label shows staleness even when no poll completes.
  setInterval(repaintLiveChips, 5000);
  return live;
}
