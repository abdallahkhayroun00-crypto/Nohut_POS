// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { signIn, type AppDef } from '../src/shared/runtime';
import { SessionClient } from '../src/shared/session';

const app = (client: 'personel' | 'yonetici'): AppDef => ({
  name: 'Synthetic', client, home: 'dashboard', nav: () => [],
  navOf: () => 'dashboard', screen: () => null,
});
const button = (root: HTMLElement, label: string) =>
  Array.from(root.querySelectorAll('button')).find(b => b.textContent === label);
const fill = (root: HTMLElement, name: string, value: string) => {
  root.querySelector<HTMLInputElement>('input[name="' + name + '"]')!.value = value;
};
describe('owner PIN recovery gate', () => {
  beforeEach(() => localStorage.clear());
  it('requires matching new PIN and calls existing MFA flow only once; clears secrets', async () => {
    const calls: any[] = [];
    const fetcher = (async (url: string, init?: RequestInit) => {
      calls.push({url, body: JSON.parse(String(init?.body))});
      return new Response(JSON.stringify({session:{status:'ok',is_owner:true,has_pin:true},accessToken:'synthetic'}));
    }) as unknown as typeof fetch;
    const onAuthed = vi.fn();
    const root = signIn(app('yonetici'), 'reachable', new SessionClient('yonetici',fetcher), onAuthed);
    button(root,'PIN Değiştir / PIN’imi Unuttum')!.click();
    fill(root,'username','owner1'); fill(root,'password','synthetic-password');
    fill(root,'code','123456'); fill(root,'pin','83924'); fill(root,'repeatPin','58291');
    root.querySelector('form')!.dispatchEvent(new Event('submit',{cancelable:true}));
    expect(calls).toHaveLength(0);
    fill(root,'repeatPin','83924');
    root.querySelector('form')!.dispatchEvent(new Event('submit',{cancelable:true}));
    await vi.waitFor(() => expect(onAuthed).toHaveBeenCalledTimes(1));
    expect(calls).toHaveLength(1);
    expect(calls[0].url).toBe('/api/auth/owner-login');
    expect(calls[0].body).toMatchObject({username:'owner1',code:'123456',pin:'83924',client:'yonetici'});
    for (const field of ['password','code','pin','repeatPin']) {
      expect(root.querySelector<HTMLInputElement>('input[name="' + field + '"]')!.value).toBe('');
    }
  });
  it('offers recovery on trusted-device unlock but not Personel', () => {
    localStorage.setItem('nohut.hasSession','1');
    const owner = signIn(app('yonetici'),'reachable',new SessionClient('yonetici'),vi.fn());
    expect(button(owner,'PIN Değiştir / PIN’imi Unuttum')).toBeDefined();
    const staff = signIn(app('personel'),'reachable',new SessionClient('personel'),vi.fn());
    expect(button(staff,'PIN Değiştir / PIN’imi Unuttum')).toBeUndefined();
    expect(staff.textContent).toContain('işletme sahibine başvurun');
  });
});
