// @vitest-environment happy-dom
import { describe, expect, it, vi } from 'vitest';
import { manualJournal } from '../src/personel/manual-work-journal';
import { manualCommandSubmit, manualEditor, manualPayload } from '../src/personel/manual-work-editor';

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

describe('manual editor queue adapter', () => {
  const id = '10000000-0000-4000-8000-000000000001';
  it('uses the same request id for authoritative confirmation', async () => {
    const send = vi.fn(async () => ({state: 'pending' as const, requestId: id, message: 'pending'}));
    const status = vi.fn(async () => ({state: 'confirmed' as const, requestId: id, message: 'saved'}));
    const submit = manualCommandSubmit('work_save', {send, status}, () => id);
    expect((await submit(manualPayload('work_save', draft))).state).toBe('confirmed');
    expect(send).toHaveBeenCalledWith('manualWork', {...manualPayload('work_save', draft), requestId: id});
    expect(status).toHaveBeenCalledWith(id);
  });
  it('rechecks the same pending request without sending again', async () => {
    const send = vi.fn(async () => ({state: 'pending' as const, requestId: id, message: 'pending'}));
    const status = vi.fn()
      .mockResolvedValueOnce({state: 'pending', requestId: id, message: 'pending'})
      .mockResolvedValueOnce({state: 'confirmed', requestId: 'wrong-id', message: 'wrong'})
      .mockResolvedValueOnce({state: 'confirmed', requestId: id, message: 'saved'});
    const submit = manualCommandSubmit('work_save', {send, status}, () => id);
    expect((await submit(manualPayload('work_save', draft))).state).toBe('pending');
    expect((await submit.checkStatus()).state).toBe('pending');
    expect((await submit.checkStatus()).state).toBe('confirmed');
    expect(send).toHaveBeenCalledTimes(1);
    expect(status.mock.calls).toEqual([[id],[id],[id]]);
  });
  it('unknown status or lost ACK cannot create another request', async () => {
    const send = vi.fn(async () => { throw new Error('network'); });
    const submit = manualCommandSubmit('plan_save', {send}, () => id);
    const payload = manualPayload('plan_save', draft);
    expect((await submit(payload)).state).toBe('pending');
    expect((await submit(payload)).requestId).toBe(id);
    expect(send).toHaveBeenCalledTimes(1);
  });
});

describe('durable manual request recovery', () => {
  const id = '10000000-0000-4000-8000-000000000001';
  const other = '10000000-0000-4000-8000-000000000002';
  const scope = { project: 'synthetic', actorId: id, deviceId: other };
  const lock = async <T,>(_name: string, fn: () => T) => fn();
  it('recovers across editor close, reload and manual operation kind without resending', async () => {
    const storage = new Map<string,string>();
    const port = { getItem: (k: string) => storage.get(k) ?? null, setItem: (k: string,v: string) => { storage.set(k,v); },
      removeItem: (k: string) => { storage.delete(k); } };
    const send = vi.fn(async () => { throw new Error('lost ACK'); });
    const status = vi.fn(async () => ({state: 'confirmed' as const, requestId: id, message: 'saved'}));
    const first = manualCommandSubmit('work_save', {send,status}, () => id, manualJournal(scope,port,lock));
    expect((await first(manualPayload('work_save',draft))).state).toBe('pending');
    expect([...storage.values()]).toEqual([id]);
    const second = manualCommandSubmit('plan_save', {send,status}, () => other, manualJournal(scope,port,lock));
    expect((await second(manualPayload('plan_save',draft))).requestId).toBe(id);
    expect((await second.checkStatus()).state).toBe('confirmed');
    expect(send).toHaveBeenCalledTimes(1);
    expect(status).toHaveBeenCalledWith(id);
    expect(storage.size).toBe(0);
  });
  it('storage failure sends nothing; different actor never reads another pending ID', async () => {
    const storage = new Map<string,string>();
    const port = { getItem: (k: string) => storage.get(k) ?? null, setItem: (k: string,v: string) => { storage.set(k,v); },
      removeItem: (k: string) => { storage.delete(k); } };
    await manualJournal(scope,port,lock).claim(id);
    expect(await manualJournal({...scope,actorId:other},port,lock).read()).toBeNull();
    const send = vi.fn();
    const journal = manualJournal(scope,{...port,getItem: () => {throw Error('blocked');}},lock);
    const submit = manualCommandSubmit('work_save',{send},()=>id,journal);
    expect((await submit(manualPayload('work_save',draft))).state).toBe('unavailable');
    expect(send).not.toHaveBeenCalled();
  });
});
