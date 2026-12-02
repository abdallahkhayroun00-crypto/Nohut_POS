// App runtime: hash routing, data loading, sign-in gate, rendering.
import type { CloudState } from './cloud';
import { cloudLabels } from './cloud';
import type { Snapshot } from './model';
import type { Client } from './permissions';
import { applyTheme, readTheme } from './profile';
import { SessionClient, authMessage, deviceId, hasStoredSession, validNewOwnerPin, legacyLoginCapabilities, type LoginCapabilities, type AuthResult } from './session';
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

type GateMode = 'login' | 'activate' | 'unlock' | 'pin' | 'owner' | 'recover' | 'confirm-device';

/** Sign-in gate: Giriş / İlk Aktivasyon (6-character code) / PIN unlock / PIN setup. */
export function signIn(app: AppDef, cloud: CloudState, client: SessionClient, onAuthed: (r: Extract<AuthResult, { ok: true }>) => void, capabilities: LoginCapabilities = legacyLoginCapabilities,
    /** Review fixture port only; production run() supplies no implementation. */
    confirmDevice?: (code: string) => Promise<AuthResult>): HTMLElement {
  const simplifiedOwner = app.client === 'yonetici' && capabilities.ownerPinLogin;
  const totpRecovery = simplifiedOwner && capabilities.ownerPinRecovery;
  const deviceConfirmation = simplifiedOwner && capabilities.ownerDeviceConfirmation === true && confirmDevice !== undefined;
  const card = h('div', { class: 'gate-card' });
  const message = h('p', { class: 'form-error', role: 'alert' });
  let mode: GateMode = hasStoredSession() ? 'unlock' : 'login';
  const say = (t: string) => { message.textContent = t; };
  let busy = false;
  const navigate = (next: GateMode) => { if (!busy) { mode = next; say(''); draw(); } };
  const field = (name: string, label: string, attrs: Record<string, string> = {}) =>
    h('input', { name, placeholder: label, 'aria-label': label, autocomplete: 'off', ...attrs });

  const submit = (fn: () => Promise<AuthResult>, button: HTMLButtonElement) => async (e: Event) => {
    e.preventDefault();
    if (busy) return;
    say('');
    busy = true;
    const controls = Array.from(card.querySelectorAll<HTMLInputElement | HTMLButtonElement>('input, button'));
    const disabled = controls.map(x => x.disabled);
    controls.forEach(x => { x.disabled = true; });
    let r: AuthResult;
    try { r = await fn(); }
    catch { r = { ok: false, error: 'unavailable', status: 0 }; }
    finally {
      busy = false;
      controls.forEach((x, i) => { x.disabled = disabled[i] ?? false; });
      button.disabled = false;
    }
    if (!r.ok) {
      say(authMessage(r.error));
      if (r.error === 'device_confirmation_required' && deviceConfirmation) {
        mode = 'confirm-device'; draw(); say('Yeni cihaz onayı gerekli.');
      }
      else if (r.error === 'owner_setup_required' && app.client === 'yonetici') {
        if (simplifiedOwner) { say('Hesap PIN girişi henüz hazır değil. Yetkili destek ile iletişime geçin.'); }
        else { mode = 'owner'; draw(); say(authMessage(r.error)); }
      }
      else if (mode !== 'recover' && (r.error === 'password_required' || r.error === 'auth_required')) { mode = 'login'; draw(); say(authMessage(r.error)); }
      return;
    }
    if (mode === 'recover' && (r.session.is_owner !== true || r.session.has_pin !== true)) { say('Sahip doğrulaması tamamlanamadı.'); return; }
    if (r.session.has_pin === false) { pending = r; mode = 'pin'; draw(); return; }
    onAuthed(r);
  };
  let pending: Extract<AuthResult, { ok: true }> | null = null;

  const draw = () => {
    const tabs = mode === 'login' || mode === 'activate' || mode === 'owner' ? h('div', { class: 'tabs gate-tabs' },
      h('button', { class: `tab ${mode === 'login' ? 'on' : ''}`, type: 'button', onclick: () => { mode = 'login'; draw(); } }, 'Giriş'),
      h('button', { class: `tab ${mode === 'activate' ? 'on' : ''}`, type: 'button', onclick: () => { mode = 'activate'; draw(); } }, 'İlk Aktivasyon'),
      ...(app.client === 'yonetici' && !simplifiedOwner
        ? [h('button', { class: `tab ${mode === 'owner' ? 'on' : ''}`, type: 'button', onclick: () => { mode = 'owner'; draw(); } }, 'Sahip Doğrulama')]
        : [])) : null;
    const button = h('button', { class: 'btn primary wide', type: 'submit' }, mode === 'confirm-device' ? 'Cihazı Onayla' : mode === 'recover' ? 'Doğrula ve PIN’i Değiştir' : mode === 'owner' ? 'Cihazı Yetkilendir' : mode === 'activate' ? 'Hesabı Etkinleştir' : mode === 'pin' ? 'PIN Kaydet' : mode === 'unlock' ? 'Aç' : 'Giriş Yap');
    let form: HTMLFormElement;
    if (mode === 'login') {
      const u = field('username', deviceConfirmation ? 'E-posta' : 'Kullanıcı adı', { autocomplete: 'username', autocapitalize: 'none', ...(deviceConfirmation ? { type: 'email' } : {}) });
      const p = field('pin', 'PIN', { type: 'password', inputmode: 'numeric', maxlength: simplifiedOwner ? '5' : '6', autocomplete: 'off' });
      form = h('form', { class: 'form' }, u, p, button);
      form.addEventListener('submit', submit(async () => {
        try { return await client.login(u.value.trim(), p.value.trim()); }
        finally { p.value = ''; }
      }, button));
    } else if (mode === 'confirm-device' && deviceConfirmation && confirmDevice) {
      const code = field('deviceCode', 'Cihaz Onay Kodu (4 haneli)', {
        type: 'password', inputmode: 'numeric', maxlength: '4', pattern: '[0-9]{4}',
      });
      form = h('form', {class:'form'}, h('h2', {}, 'Yeni Cihaz Onayı'), code, button,
        h('button',{class:'btn ghost wide',type:'button',onclick:()=>navigate('login')},'Vazgeç'));
      const perform = submit(async () => {
        try { return await confirmDevice(code.value); }
        finally { code.value=''; }
      }, button);
      form.addEventListener('submit', e => {
        if (!/^[0-9]{4}$/.test(code.value)) {
          e.preventDefault(); say('Cihaz onay kodu 4 rakam olmalıdır.'); return;
        }
        void perform(e);
      });
    } else if (mode === 'recover' && totpRecovery) {
      const u = field('username', 'Kullanıcı adı', { autocomplete: 'username', autocapitalize: 'none' });
      const c = field('code', 'Google Authenticator (6 hane)', { type: 'password', inputmode: 'numeric', maxlength: '6' });
      const n = field('pin', 'Yeni PIN (5 haneli)', { type: 'password', inputmode: 'numeric', maxlength: '5' });
      const repeat = field('repeatPin', 'Yeni PIN tekrar', { type: 'password', inputmode: 'numeric', maxlength: '5' });
      form = h('form', { class: 'form' }, h('h2', {}, 'PIN Değiştir / PIN’imi Unuttum'),
        h('p', { class: 'muted' }, 'Google Authenticator kodunuzla hesap PIN’inizi yenileyin. Diğer yönetici oturumları kapatılır.'),
        u, c, n, repeat, button,
        h('button', { class: 'btn ghost wide', type: 'button', onclick: () => navigate('login') }, 'Girişe Dön'));
      form.addEventListener('submit', async e => {
        e.preventDefault();
        if (busy) return;
        if (!u.value.trim() || !/^[0-9]{6}$/.test(c.value.trim()) ||
            !validNewOwnerPin(n.value.trim()) || n.value.trim() !== repeat.value.trim()) {
          say('Kullanıcı adı, geçerli doğrulama kodu ve eşleşen güçlü 5 haneli PIN girin.');
          return;
        }
        busy = true;
        say('');
        const controls = Array.from(card.querySelectorAll<HTMLInputElement | HTMLButtonElement>('input, button'));
        const disabled = controls.map(x => x.disabled);
        controls.forEach(x => { x.disabled = true; });
        try {
          const result = await client.recoverOwnerPin(u.value.trim(), c.value.trim(), n.value.trim());
          if (!result.ok) { say(authMessage(result.error)); return; }
          mode = 'login'; draw(); say('PIN değiştirildi. Yeni PIN ile giriş yapın.');
        } catch { say(authMessage('unavailable')); }
        finally {
          c.value = ''; n.value = ''; repeat.value = '';
          busy = false;
          controls.forEach((x, i) => { x.disabled = disabled[i] ?? false; });
        }
      });
    } else if (mode === 'owner' || mode === 'recover') {
      const u = field('username', 'Kullanıcı adı', { autocomplete: 'username', autocapitalize: 'none' });
      const p = field('password', 'Sahip bulut şifresi', { type: 'password', autocomplete: 'current-password' });
      const recovery = mode === 'recover';
      const c = field('code', 'Google Authenticator (6 hane)', { type: 'password', inputmode: 'numeric', maxlength: '6' });
      const n = field('pin', recovery ? 'Yeni PIN (5 haneli)' : '5 haneli PIN', { type: 'password', inputmode: 'numeric', maxlength: '5' });
      const repeat = field('repeatPin', 'Yeni PIN tekrar', { type: 'password', inputmode: 'numeric', maxlength: '5' });
      form = h('form', { class: 'form' },
        ...(recovery ? [h('h2', {}, 'PIN Değiştir / PIN’imi Unuttum'),
          h('p', { class: 'muted' }, 'Sahip bulut şifresi ve Google Authenticator ile yalnızca bu tarayıcının PIN’ini değiştirin.')] : []),
        u, p, c, n, ...(recovery ? [repeat] : []), button,
        ...(recovery ? [h('button', { class: 'btn ghost wide', type: 'button', onclick: () => navigate('login') }, 'Girişe Dön')] : []));
      const perform = submit(async () => {
        try { return await client.ownerLogin(u.value.trim(), p.value, c.value.trim(), n.value.trim()); }
        finally { p.value = ''; c.value = ''; n.value = ''; repeat.value = ''; }
      }, button);
      form.addEventListener('submit', (e) => {
        if (recovery && (!validNewOwnerPin(n.value.trim()) || n.value.trim() !== repeat.value.trim())) {
          e.preventDefault();
          say('Eşleşen, güçlü 5 haneli yeni PIN girin.');
          return;
        }
        void perform(e);
      });
    } else if (mode === 'activate') {
      const u = field('username', 'Kullanıcı adı', { autocomplete: 'username', autocapitalize: 'none' });
      const c = field('code', 'Aktivasyon kodu (6 karakter)', { maxlength: '7', autocapitalize: 'characters' });
      const n = field('pin', 'Seçeceğiniz 5 haneli PIN', { type: 'password', inputmode: 'numeric', maxlength: '5' });
      form = h('form', { class: 'form' }, u, c, n, button);
      form.addEventListener('submit', submit(async () => {
        try { return await client.activate(u.value.trim(), c.value, n.value.trim()); }
        finally { c.value = ''; n.value = ''; }
      }, button));
    } else if (mode === 'unlock') {
      const n = field('pin', 'PIN', { type: 'password', inputmode: 'numeric', maxlength: '5' });
      form = h('form', { class: 'form' }, n, button,
        h('button', { class: 'btn ghost wide', type: 'button', onclick: () => { mode = 'login'; draw(); } }, 'Kullanıcı adı ve PIN ile giriş'));
      form.addEventListener('submit', submit(async () => {
        try { return await client.unlock(n.value.trim()); }
        finally { n.value = ''; }
      }, button));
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
      ...((mode === 'login' || mode === 'unlock') && app.client === 'yonetici'
        ? simplifiedOwner && !totpRecovery
          ? [h('p', { class: 'muted small' }, 'PIN kurtarma henüz etkin değil. Yetkili destek ile iletişime geçin.')]
          : [h('button', { type: 'button', class: 'btn ghost wide', onclick: () => navigate('recover') }, 'PIN Değiştir / PIN’imi Unuttum')] : []),
      ...((mode === 'login' || mode === 'unlock') && app.client === 'personel'
        ? [h('p', { class: 'muted small' }, 'PIN’inizi unuttuysanız işletme sahibine başvurun.')] : []),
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
      const capabilities = await session.loginCapabilities();
      root.replaceChildren(signIn(app, state.cloud, session, (r) => {
        authed = true;
        lastAuth = r;
        void load();
      }, capabilities));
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
