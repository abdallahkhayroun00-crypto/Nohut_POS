// Review candidate: no live command channel until the release gates pass.
import { h } from '../shared/ui';
import type { CommandResult } from '../shared/commands';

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

/** No break, employee selector, approval or clock controls. */
export function manualEditor(kind: ManualKind, initial: ManualDraft,
  submit?: (payload: ReturnType<typeof manualPayload>) => Promise<CommandResult>): HTMLElement {
  const date = h('input', { type: 'date', value: initial.date, required: true });
  const start = h('input', { type: 'time', value: initial.start, required: true });
  const end = h('input', { type: 'time', value: initial.end, required: true });
  const note = h('textarea', { maxlength: 200 }, initial.note ?? '');
  const off = h('input', { type: 'checkbox' });
  off.checked = kind === 'plan_save' && initial.dayOff === true;
  const status = h('p', { role: 'status', class: 'muted' },
    submit ? '' : 'Uzaktan kayıt henüz etkin değil.');
  const save = h('button', { type: 'submit', class: 'btn primary', disabled: !submit }, 'Kaydet');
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
    h('label', {}, 'Not (isteğe bağlı)', note), status, save);
  let locked = false;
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
      // Pending or uncertain outcome must never create a second request.
      if (result.state === 'rejected' || result.state === 'unavailable') {
        locked = false; save.disabled = false;
      }
    } catch {
      status.textContent = 'Sonuç doğrulanamadı; tekrar göndermeden önce kayıtları kontrol edin.';
    }
  });
  return form;
}
