// Real-time reconciliation (owner request 2026-12-06): a cheap authorized
// watermark read every few seconds while the app is visible. When a topic
// marker changes the affected projection is refetched through the normal
// permission-checked reads; after any outage everything is reconciled once.
// Correctness never depends on a push channel; a push transport may only
// trigger `poke()` sooner.
export type Marks = Record<string, string>;
export interface MarkReply { marks: Marks; lastSyncAt: string | null }

export type LiveState = 'connecting' | 'live' | 'reconnecting' | 'paused';
export interface LiveStatus {
  state: LiveState;
  /** Wall-clock ms of the last successful watermark read (null = never). */
  lastOkAt: number | null;
  /** When Windows last uploaded to the cloud (ISO), as reported by the server. */
  lastSyncAt: string | null;
  failures: number;
}

export interface LiveOptions {
  fetchMarks: () => Promise<MarkReply>;
  /** Changed topics; ['*'] = unknown scope, reconcile everything. */
  onChange: (topics: string[]) => void | Promise<void>;
  onStatus?: (s: LiveStatus) => void;
  intervalMs?: number;
  maxBackoffMs?: number;
  now?: () => number;
  setTimer?: (fn: () => void, ms: number) => unknown;
  clearTimer?: (t: unknown) => void;
}

export class LiveSync {
  private marks: Marks | null = null;
  private timer: unknown = null;
  private running = false;
  private inFlight = false;
  private status: LiveStatus = { state: 'connecting', lastOkAt: null, lastSyncAt: null, failures: 0 };
  private readonly interval: number;
  private readonly maxBackoff: number;
  private readonly now: () => number;
  private readonly setT: (fn: () => void, ms: number) => unknown;
  private readonly clearT: (t: unknown) => void;

  constructor(private readonly o: LiveOptions) {
    this.interval = o.intervalMs ?? 4000;
    this.maxBackoff = o.maxBackoffMs ?? 60000;
    this.now = o.now ?? (() => Date.now());
    this.setT = o.setTimer ?? ((fn, ms) => setTimeout(fn, ms));
    this.clearT = o.clearTimer ?? ((t) => clearTimeout(t as ReturnType<typeof setTimeout>));
  }

  get current(): LiveStatus { return this.status; }

  start(): void {
    if (this.running) return;
    this.running = true;
    this.schedule(0);
  }

  stop(): void {
    this.running = false;
    if (this.timer != null) this.clearT(this.timer);
    this.timer = null;
    this.marks = null; // a later start re-baselines and reconciles
    this.emit({ ...this.status, state: 'paused' });
  }

  /** Check now (tab became visible, network came back, push hint). */
  poke(): void {
    if (!this.running) return;
    if (this.timer != null) this.clearT(this.timer);
    this.schedule(0);
  }

  private schedule(ms: number): void {
    this.timer = this.setT(() => { this.timer = null; void this.tick(); }, ms);
  }

  private emit(s: LiveStatus): void { this.status = s; this.o.onStatus?.(s); }

  private async tick(): Promise<void> {
    if (!this.running || this.inFlight) return;
    this.inFlight = true;
    try {
      const reply = await this.o.fetchMarks();
      const wasDown = this.status.failures > 0;
      const prev = this.marks;
      this.marks = reply.marks;
      this.emit({ state: 'live', lastOkAt: this.now(), lastSyncAt: reply.lastSyncAt, failures: 0 });
      let changed: string[] = [];
      if (prev === null) changed = this.status.lastOkAt !== null && wasDown ? ['*'] : [];
      else changed = Object.keys({ ...prev, ...reply.marks }).filter((k) => prev[k] !== reply.marks[k]);
      if (wasDown) changed = ['*'];
      if (changed.length > 0) await this.o.onChange(changed);
      if (this.running) this.schedule(this.interval);
    } catch {
      const failures = this.status.failures + 1;
      this.emit({ ...this.status, state: 'reconnecting', failures });
      if (this.running) this.schedule(Math.min(this.maxBackoff, this.interval * 2 ** Math.min(failures, 5)));
    } finally {
      this.inFlight = false;
    }
  }
}

const two = (n: number) => String(n).padStart(2, '0');

/** Header text: never claims live data it does not have. */
export function liveLabel(s: LiveStatus, nowMs: number): { level: 'live' | 'warn' | 'off'; text: string } {
  const at = s.lastOkAt === null ? null : new Date(s.lastOkAt + 3 * 3600 * 1000);
  const hhmmss = at ? `${two(at.getUTCHours())}:${two(at.getUTCMinutes())}:${two(at.getUTCSeconds())}` : '—';
  if (s.state === 'live') {
    if (nowMs - (s.lastOkAt ?? 0) > 30000) return { level: 'warn', text: `Canlı bağlantı gecikti · son: ${hhmmss}` };
    return { level: 'live', text: `Canlı · son güncelleme ${hhmmss}` };
  }
  if (s.state === 'reconnecting') return { level: 'off', text: `Bağlantı yok, yeniden deneniyor · son: ${hhmmss}` };
  if (s.state === 'paused') return { level: 'warn', text: `Duraklatıldı · son: ${hhmmss}` };
  return { level: 'warn', text: 'Bağlanıyor…' };
}
