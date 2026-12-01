// Review candidate: no live command channel until the release gates pass.
import { h } from '../shared/ui';
import type { ManualJournal } from './manual-work-journal';
import { newRequestId, type CommandChannel, type CommandResult } from '../shared/commands';

export type ManualKind = 'work_save' | 'plan_save';
export interface ManualDraft {
  date: string;
  start: string;
  end: string;
  dayOff?: boolean;
  note?: string;
  id?: string;
  expectedUpdatedAt?: string;
}
const validDay = (v: string) => /^\d{4}-\d{2}-\d{2}$/.test(v) &&
  Number.isFinite(Date.parse(v)) && new Date(v).toISOString().slice(0,10) === v;
const validTime = (v: string) => /^([01]\d|2[0-3]):[0-5]\d$/.test(v);

export function manualPayload(kind: ManualKind, d: ManualDraft) {
  if (!validDay(d.date)) throw new Error('Tarih geçersiz');
  const off = kind === 'plan_save' && d.dayOff === true;
  if (!off && (!validTime(d.start) || !validTime(d.end))) throw new Error('Başlangıç ve bitiş saatini girin.');
  if ((d.id !== undefined) !== (d.expectedUpdatedAt !== undefined) ||
      (d.id !== undefined && (!d.id.trim() || !d.expectedUpdatedAt?.trim()))) {
    throw new Error('Kayıt sürümü eksik; yeniden yükleyin.');
  }
  const note = (d.note ?? '').trim();
  if (note.length > 200) throw new Error('Not çok uzun');
  return {
    action: kind, date: d.date, start: off ? '' : d.start, end: off ? '' : d.end, note,
    ...(kind === 'plan_save' ? { dayOff: off } : {}),
    ...(d.id !== undefined ? { id: d.id, expectedUpdatedAt: d.expectedUpdatedAt } : {}),
  };
}

/** One request per save. Check only that request if the enqueue ACK is lost.
 * Do not recreate a request on pending, missing status or network failure.
 * The caller supplies an authenticated, release-gated channel.
 */
export function manualCommandSubmit(kind: ManualKind, channel: CommandChannel,
  makeId: () => string = newRequestId, journal?: ManualJournal) {
  let active: string | undefined;
  let checking = false;
  let confirmed: CommandResult | undefined;
  const checkStatus = async (): Promise<CommandResult> => {
    if (!active && journal) {
      try { active = (await journal.read()) ?? undefined; }
      catch { return { state: 'pending', message: 'Bekleyen kayıt doğrulanamadı.' }; }
    }
    const id = active;
    if (!id) return { state: 'unavailable', message: 'Kontrol edilecek kayıt yok.' };
    if (confirmed) return confirmed;
    const pending = { state: 'pending' as const, requestId: id, message: 'Kayıt sonucu henüz doğrulanmadı.' };
    if (!channel.status || checking) return pending;
    checking = true;
    try {
      const result = await channel.status(id);
      if (result.requestId === id && result.state === 'confirmed') {
        if (journal) await journal.clear(id);
        confirmed = result;
        return result;
      }
      // Unknown or reconciliation-required states are not proof of failure.
      return pending;
    } catch { return pending; }
    finally { checking = false; }
  };
  const send = async (payload: ReturnType<typeof manualPayload>): Promise<CommandResult> => {
    if (active) return { state: 'pending', requestId: active, message: 'Önceki kayıt doğrulanmayı bekliyor.' };
    if (payload.action !== kind) return { state: 'rejected', message: 'Kayıt türü geçersiz' };
    const id = makeId();
    active = id;
    if (journal) {
      try {
        const claim = await journal.claim(id);
        active = claim.id;
        if (!claim.created) return { state: 'pending', requestId: claim.id, message: 'Önceki kayıt doğrulanmayı bekliyor.' };
      } catch {
        active = undefined;
        return { state: 'unavailable', message: 'Güvenli kayıt saklama kullanılamıyor; işlem gönderilmedi.' };
      }
    }
    try {
      const result = await channel.send(kind === 'work_save' ? 'manualWork' : 'manualPlan', { ...payload, requestId: id });
      if ((result.state === 'unavailable' || result.state === 'rejected') &&
          (result.requestId === undefined || result.requestId === id)) {
        if (journal) await journal.clear(id);
        active = undefined; return result;
      }
      if (result.requestId !== id) return { state: 'pending', requestId: id, message: 'Kayıt kimliği doğrulanamadı.' };
      if (result.state === 'confirmed') {
        if (journal) await journal.clear(id);
        confirmed = result; return result;
      }
      return await checkStatus();
    } catch {
      return { state: 'pending', requestId: id, message: 'Kayıt sonucu belirsiz; tekrar göndermeden önce kontrol edin.' };
    }
  };
  return Object.assign(send, { checkStatus, recover: journal ? checkStatus : undefined });
}

type ManualSubmit = ((payload: ReturnType<typeof manualPayload>) => Promise<CommandResult>) & {
  checkStatus?: () => Promise<CommandResult>;
  recover?: () => Promise<CommandResult>;
};

/** No break, employee selector, approval or clock controls. */
export function manualEditor(kind: ManualKind, initial: ManualDraft,
  submit?: ManualSubmit): HTMLElement {
  const date = h('input', { type: 'date', value: initial.date, required: true });
  const start = h('input', { type: 'time', value: initial.start, required: true });
  const end = h('input', { type: 'time', value: initial.end, required: true });
  const note = h('textarea', { maxlength: 200 }, initial.note ?? '');
  const off = h('input', { type: 'checkbox' });
  off.checked = kind === 'plan_save' && initial.dayOff === true;
  const status = h('p', { role: 'status', class: 'muted' },
    submit ? '' : 'Uzaktan kayıt henüz etkin değil.');
  const save = h('button', { type: 'submit', class: 'btn primary', disabled: !submit }, 'Kaydet');
  const check = h('button', { type: 'button', class: 'btn', hidden: true }, 'Kayıt durumunu kontrol et');
  check.addEventListener('click', async () => {
    if (!submit?.checkStatus || check.disabled) return;
    check.disabled = true;
    try {
      const result = await submit.checkStatus();
      status.textContent = result.state === 'confirmed' ? 'Kaydedildi' : result.message;
      check.hidden = result.state === 'confirmed';
    } catch { status.textContent = 'Kayıt sonucu henüz doğrulanmadı.'; }
    finally { check.disabled = false; }
  });
  const toggle = () => {
    start.disabled = off.checked; end.disabled = off.checked;
    start.required = !off.checked; end.required = !off.checked;
  };
  off.addEventListener('change', toggle);
  toggle();
  const form = h('form', { class: 'card' },
    h('h3', {}, kind === 'work_save' ? (initial.id ? 'Mesai Düzenle' : 'Mesai Ekle')
      : (initial.id ? 'Vardiya Düzenle' : 'Vardiya Ekle')),
    h('label', {}, 'Tarih', date),
    kind === 'plan_save' ? h('label', {}, 'İzinli gün', off) : null,
    h('label', {}, 'Başlangıç', start), h('label', {}, 'Bitiş', end),
    h('label', {}, 'Not (isteğe bağlı)', note), status, save, check);
  let locked = Boolean(submit?.recover);
  if (submit?.recover) {
    save.disabled = true;
    void submit.recover().then(result => {
      if (result.state === 'unavailable') { locked = false; save.disabled = false; return; }
      status.textContent = result.state === 'confirmed' ? 'Kaydedildi' : result.message;
      check.hidden = result.state !== 'pending' || !submit.checkStatus;
    }).catch(() => {
      status.textContent = 'Bekleyen kayıt doğrulanamadı.';
      check.hidden = !submit.checkStatus;
    });
  }
  form.addEventListener('submit', async event => {
    event.preventDefault();
    if (!submit || locked) return;
    let payload: ReturnType<typeof manualPayload>;
    try {
      payload = manualPayload(kind, { ...initial, date: date.value,
        start: start.value, end: end.value, dayOff: off.checked, note: note.value });
    } catch (e) { status.textContent = (e as Error).message; return; }
    locked = true; save.disabled = true;
    try {
      const result = await submit(payload);
      status.textContent = result.state === 'confirmed' ? 'Kaydedildi' : result.message;
      check.hidden = result.state !== 'pending' || !submit.checkStatus;
      // Pending or uncertain outcome must never create a second request.
      if (result.state === 'rejected' || result.state === 'unavailable') {
        locked = false; save.disabled = false;
      }
    } catch {
      status.textContent = 'Sonuç doğrulanamadı; tekrar göndermeden önce kayıtları kontrol edin.';
      check.hidden = !submit.checkStatus;
    }
  });
  return form;
}
