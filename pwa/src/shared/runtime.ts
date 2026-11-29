// App runtime: hash routing, data loading, sign-in gate, rendering.
import type { CloudState } from './cloud';
import { cloudLabels } from './cloud';
import type { Snapshot } from './model';
import type { Client } from './permissions';
import { applyTheme, readTheme } from './profile';
import { SessionClient, authMessage, deviceId, hasStoredSession, type AuthResult } from './session';
import { type DataSource, createSource } from './source';
import { type Ctx, type NavItem, type Screen, closeSheet, h, ic, makeCan, shell } from './ui';

export interface AppDef {
  name: string;
  client: Client;
  home: string;
  nav(ctx: Ctx): NavItem[];
  /** Which primary tab a sub-route belongs to. */
  navOf(route: string): string;
  screen(route: string, params: URLSearchParams, ctx: Ctx): Screen | null;
}

export function parseRoute(hash: string, home: string): { route: string; params: URLSearchParams } {
  const raw = hash.replace(/^#\/?/, '');
  const [route, query] = raw.split('?');
  return { route: route || home, params: new URLSearchParams(query ?? '') };
}

type GateMode = 'login' | 'activate' | 'unlock' | 'pin';

/** Sign-in gate: Giriş / İlk Aktivasyon (6-character code) / PIN unlock / PIN setup. */
function signIn(app: AppDef, cloud: CloudState, client: SessionClient, onAuthed: (r: Extract<AuthResult, { ok: true }>) => void): HTMLElement {
  const card = h('div', { class: 'gate-card' });
  const message = h('p', { class: 'form-error', role: 'alert' });
  let mode: GateMode = hasStoredSession() ? 'unlock' : 'login';
  const say = (t: string) => { message.textContent = t; };
  const field = (name: string, label: string, attrs: Record<string, string> = {}) =>
    h('input', { name, placeholder: label, 'aria-label': label, autocomplete: 'off', ...attrs });

  const submit = (fn: () => Promise<AuthResult>, button: HTMLButtonElement) => async (e: Event) => {
    e.preventDefault();
    say('');
    button.disabled = true;
    const r = await fn();
    button.disabled = false;
    if (!r.ok) {
      say(authMessage(r.error));
      if (r.error === 'password_required' || r.error === 'auth_required') { mode = 'login'; draw(); say(authMessage(r.error)); }
      return;
    }
    if (r.session.has_pin === false) { pending = r; mode = 'pin'; draw(); return; }
    onAuthed(r);
  };
  let pending: Extract<AuthResult, { ok: true }> | null = null;

  const draw = () => {
    const tabs = mode === 'login' || mode === 'activate' ? h('div', { class: 'tabs gate-tabs' },
      h('button', { class: `tab ${mode === 'login' ? 'on' : ''}`, type: 'button', onclick: () => { mode = 'login'; draw(); } }, 'Giriş'),
      h('button', { class: `tab ${mode === 'activate' ? 'on' : ''}`, type: 'button', onclick: () => { mode = 'activate'; draw(); } }, 'İlk Aktivasyon')) : null;
    const button = h('button', { class: 'btn primary wide', type: 'submit' }, mode === 'activate' ? 'Hesabı Etkinleştir' : mode === 'pin' ? 'PIN Kaydet' : mode === 'unlock' ? 'Aç' : 'Giriş Yap');
    let form: HTMLFormElement;
    if (mode === 'login') {
      const u = field('username', 'Kullanıcı adı', { autocomplete: 'username', autocapitalize: 'none' });
      const p = field('password', 'Şifre', { type: 'password', autocomplete: 'current-password' });
      form = h('form', { class: 'form' }, u, p, button);
      form.addEventListener('submit', submit(() => client.login(u.value.trim(), p.value), button));
    } else if (mode === 'activate') {
      const u = field('username', 'Kullanıcı adı', { autocomplete: 'username', autocapitalize: 'none' });
      const c = field('code', 'Aktivasyon kodu (6 karakter)', { maxlength: '7', autocapitalize: 'characters' });
      const p = field('password', 'Yeni şifre (en az 10 karakter)', { type: 'password', autocomplete: 'new-password' });
      const n = field('pin', 'Bu cihaz için 5 haneli PIN', { type: 'password', inputmode: 'numeric', maxlength: '5' });
      form = h('form', { class: 'form' }, u, c, p, n, button);
      form.addEventListener('submit', submit(() => client.activate(u.value.trim(), c.value, p.value, n.value.trim()), button));
    } else if (mode === 'unlock') {
      const n = field('pin', 'PIN', { type: 'password', inputmode: 'numeric', maxlength: '5' });
      form = h('form', { class: 'form' }, n, button,
        h('button', { class: 'btn ghost wide', type: 'button', onclick: () => { mode = 'login'; draw(); } }, 'Şifreyle giriş'));
      form.addEventListener('submit', submit(() => client.unlock(n.value.trim()), button));
    } else {
      const n = field('pin', 'Yeni 5 haneli PIN', { type: 'password', inputmode: 'numeric', maxlength: '5' });
      form = h('form', { class: 'form' }, n, button);
      form.addEventListener('submit', async (e) => {
        e.preventDefault();
        say('');
        const r = await client.setPin(n.value.trim());
        if (!r.ok) return say(authMessage(r.error));
        if (pending) onAuthed({ ...pending, session: { ...pending.session, has_pin: true } });
      });
    }
    card.replaceChildren(
      h('img', { class: 'gate-logo', src: '/icons/icon-192.png', alt: 'Nohut Falafel' }),
      h('h1', {}, app.name),
      ...(tabs ? [tabs] : []),
      form,
      message,
      h('p', { class: `chip ${cloud === 'reachable' ? 'ok' : 'off'} inline` }, h('span', { class: 'dot' }), `Bulut: ${cloudLabels[cloud]}`),
    );
  };
  draw();
  return h('div', { class: 'gate' }, card);
}

export async function run(app: AppDef) {
  const root = document.getElementById('app')!;
  document.documentElement.dataset.app = app.client;
  applyTheme(readTheme());
  root.replaceChildren(h('div', { class: 'loading' }, ic('sync', 28)));

  const source: DataSource = await createSource(app.client === 'yonetici' ? 'yonetici' : 'personel');
  let snapshot: Snapshot | null = null;
  let fixtures = false;
  let authed = false;
  let lastAuth: Extract<AuthResult, { ok: true }> | null = null;
  const session = new SessionClient(app.client);

  const render = () => {
    if (!snapshot) return;
    const { route, params } = parseRoute(location.hash, app.home);
    const ctx: Ctx = {
      snap: snapshot,
      client: app.client,
      now: new Date(),
      fixtures,
      can: makeCan(snapshot, app.client),
      go: (r) => {
        closeSheet();
        if (`#/${r}` === location.hash) render();
        else location.hash = `#/${r}`;
      },
      rerender: render,
      send: (kind, payload) => source.commands.send(kind, payload),
    };
    const screen = app.screen(route, params, ctx) ?? app.screen(app.home, new URLSearchParams(), ctx)!;
    const y = window.scrollY;
    root.replaceChildren(...shell(ctx, app.name, app.nav(ctx), app.navOf(route), screen));
    window.scrollTo({ top: y });
  };

  const load = async () => {
    const state = await source.load(authed && lastAuth ? { accessToken: session.accessToken, deviceId: deviceId(), client: app.client === 'yonetici' ? 'yonetici' : 'personel', info: lastAuth.session } : null);
    if (state.kind === 'signedOut') {
      snapshot = null;
      root.replaceChildren(signIn(app, state.cloud, session, (r) => {
        authed = true;
        lastAuth = r;
        void load();
      }));
      return;
    }
    if (state.kind === 'awaitingData') {
      snapshot = null;
      root.replaceChildren(h('div', { class: 'gate' }, h('div', { class: 'gate-card' },
        h('img', { class: 'gate-logo', src: '/icons/icon-192.png', alt: 'Nohut Falafel' }),
        h('h1', {}, app.name),
        h('p', { class: 'muted' }, 'Giriş yapıldı. Canlı veriler, restoranın İlk Senkronizasyonu tamamlandıktan sonra burada görünür.'),
        h('p', { class: `chip ${state.cloud === 'reachable' ? 'ok' : 'off'} inline` }, h('span', { class: 'dot' }), `Bulut: ${cloudLabels[state.cloud]}`),
        h('button', { class: 'btn ghost wide', type: 'button', onclick: async () => { await session.logout(); authed = false; lastAuth = null; void load(); } }, 'Çıkış'))));
      return;
    }
    snapshot = state.snapshot;
    fixtures = state.fixtures;
    render();
  };

  window.addEventListener('hashchange', () => {
    window.scrollTo({ top: 0 });
    render();
  });
  window.addEventListener('online', load);
  window.addEventListener('offline', render);
  document.addEventListener('visibilitychange', () => document.visibilityState === 'visible' && load());
  await load();
  if ('serviceWorker' in navigator && import.meta.env.PROD) navigator.serviceWorker.register('/sw.js').catch(() => undefined);
}
