// @vitest-environment happy-dom
import { describe, expect, it, vi } from 'vitest';
import { manualEditor, manualPayload } from '../src/personel/manual-work-editor';

const draft = { date: '2026-11-30', start: '05:00', end: '23:00' };

describe('manual workforce editor', () => {
  it('accepts 18-hour and overnight intervals without break or identity inputs', () => {
    expect(manualPayload('work_save', draft)).toEqual({ ...draft, action: 'work_save', note: '' });
    expect(manualPayload('plan_save', {...draft, start: '22:00', end: '16:00'})).toMatchObject({ dayOff: false, start: '22:00', end: '16:00' });
    expect(manualPayload('plan_save', {...draft, dayOff: true})).toMatchObject({ dayOff: true, start: '', end: '' });
  });
  it('requires a version for edits and rejects invalid calendar dates', () => {
    expect(() => manualPayload('work_save', {...draft, id: 'w1'})).toThrow();
    expect(() => manualPayload('work_save', {...draft, date: '2026-11-31'})).toThrow();
    expect(manualPayload('work_save', {...draft, id: 'w1', expectedUpdatedAt: 'v1'})).toMatchObject({id: 'w1', expectedUpdatedAt: 'v1'});
  });
  it('does not offer saving without a connected authority', () => {
    const form = manualEditor('work_save', draft);
    expect(form.querySelector<HTMLButtonElement>('button')!.disabled).toBe(true);
    expect(form.textContent).not.toMatch(/Mola|Onayla|Mesai Başlat|Mesai Bitir/);
  });
  it('pending response cannot submit twice or display Kaydedildi', async () => {
    const submit = vi.fn(async () => ({state: 'pending' as const, message: 'Kayıt bekleniyor'}));
    const form = manualEditor('work_save', draft, submit);
    form.dispatchEvent(new Event('submit', {cancelable: true}));
    await Promise.resolve();
    form.dispatchEvent(new Event('submit', {cancelable: true}));
    expect(submit).toHaveBeenCalledTimes(1);
    expect(form.textContent).not.toContain('Kaydedildi');
    expect(form.querySelector<HTMLButtonElement>('button')!.disabled).toBe(true);
  });
});
