// Phase 3B-2 Login BFF (spec §23, §24.2): same-origin Cloudflare Pages
// Functions between the web apps and Supabase Auth. The refresh token lives
// only in an HttpOnly cookie; the short-lived access token is handed to the
// page in memory, and after a reopen only once the trusted-device PIN has
// been verified on the server. Identity always comes from the provider JWT;
// the database wrappers (public.nohut_*) decide everything else.
//
// No secret is needed: only the Supabase URL and the PUBLISHABLE key.
// Accounts are signed in as `<username>@<NOHUT_LOGIN_DOMAIN>` in Supabase Auth.

export interface BffEnv {
  SUPABASE_URL?: string;
  SUPABASE_PUBLISHABLE_KEY?: string;
  /** Domain of the provider e-mail used for usernames. Default users.nohut.invalid */
  NOHUT_LOGIN_DOMAIN?: string;
  // Server-side deployment configuration. Never derive an owner identity by transliteration.
  NOHUT_OWNER_USERNAME?: string;
  NOHUT_OWNER_LOCAL_USERNAME?: string;
  NOHUT_OWNER_EMAIL?: string;
  NOHUT_OWNER_USER_ID?: string;
}

export type Fetcher = (input: string, init?: RequestInit) => Promise<Response>;

export const COOKIE = '__Host-nohut_rt';
const COOKIE_MAX_AGE = 30 * 24 * 3600;
const MAX_BODY = 4096;
const USERNAME = /^[a-z0-9][a-z0-9._-]{2,31}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const CLIENTS = new Set(['personel', 'yonetici']);

/** Best-effort per-isolate throttle; Supabase Auth also rate-limits. */
export class Throttle {
  private hits = new Map<string, { n: number; until: number }>();
  constructor(private limit = 5, private windowMs = 15 * 60_000, private now = () => Date.now()) {}
  blocked(key: string): boolean {
    const h = this.hits.get(key);
    if (!h) return false;
    if (this.now() > h.until) { this.hits.delete(key); return false; }
    return h.n >= this.limit;
  }
  fail(key: string): void {
    const h = this.hits.get(key);
    if (!h || this.now() > h.until) this.hits.set(key, { n: 1, until: this.now() + this.windowMs });
    else h.n++;
  }
  clear(key: string): void { this.hits.delete(key); }
}

/** Username checks before the PIN step (owner 2026-12-19): 30 per IP per
 *  15 minutes, so names cannot be listed quickly. */
const checkThrottle = new Throttle(30, 15 * 60_000);

interface Tokens { access_token: string; refresh_token: string; expires_in?: number }

class BffError extends Error {
  constructor(readonly status: number, readonly code: string) { super(code); }
}

/** Who asks, in words for the approval card (owner 2026-12-22): "PWA ·
 *  Chrome · Android · Yer: Paris, Fransa". The place comes from the network address
 *  (Cloudflare), never from the phone; on mobile data it can be another city.
 *  Room for the place is kept inside the 60 characters the database stores. */
export function deviceLabel(request: Request, sent: unknown): string {
  const ua = request.headers.get('User-Agent') ?? '';
  const own = String(sent ?? '').replace(/Yer:/gi, '').replace(/[^\p{L}\p{N} ·.,_()+-]/gu, '').replace(/\s+/g, ' ').trim();
  let who: string;
  if (/^Mozilla\//.test(ua)) {
    const browser = /SamsungBrowser/.test(ua) ? 'Samsung Internet' : /OPR\/|Opera/.test(ua) ? 'Opera'
      : /Edg(e|A|iOS)?\//.test(ua) ? 'Edge' : /YaBrowser/.test(ua) ? 'Yandex' : /Firefox|FxiOS/.test(ua) ? 'Firefox'
      : /Chrome|CriOS/.test(ua) ? 'Chrome' : /Safari|iPhone|iPad/.test(ua) ? 'Safari' : '';
    const system = /iPhone|iPod/.test(ua) ? 'iPhone' : /iPad/.test(ua) ? 'iPad' : /Android/.test(ua) ? 'Android'
      : /Windows/.test(ua) ? 'Windows' : /Mac OS X/.test(ua) ? 'Mac' : /CrOS/.test(ua) ? 'ChromeOS' : /Linux/.test(ua) ? 'Linux' : '';
    who = [own === 'PWA' ? 'PWA' : 'Web', browser, system].filter(Boolean).join(' · ');
  } else {
    who = own ? `APK · ${own}` : 'APK';
  }
  const cf = (request as unknown as { cf?: { country?: unknown; city?: unknown } }).cf;
  const code = String(cf?.country ?? request.headers.get('CF-IPCountry') ?? '').toUpperCase();
  const city = String(cf?.city ?? '').replace(/[^\p{L} .'-]/gu, '').trim();
  let country = '';
  if (code === 'T1') country = 'Tor';
  else if (/^[A-Z]{2}$/.test(code) && code !== 'XX') {
    try { country = new Intl.DisplayNames(['tr'], { type: 'region' }).of(code) ?? code; } catch { country = code; }
  }
  const place = [city, country].filter(Boolean).join(', ').slice(0, 28);
  return place ? `${who.slice(0, 52 - place.length).replace(/[ ·]+$/, '')} · Yer: ${place}` : who.slice(0, 60);
}

function json(status: number, body: unknown, cookie?: string): Response {
  const headers = new Headers({
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    'Referrer-Policy': 'no-referrer',
  });
  if (cookie) headers.append('Set-Cookie', cookie);
  return new Response(JSON.stringify(body), { status, headers });
}

export const setCookie = (refresh: string) =>
  `${COOKIE}=${encodeURIComponent(refresh)}; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=${COOKIE_MAX_AGE}`;
export const clearCookie = () => `${COOKIE}=; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=0`;

/** The provider account still needs a password string; people never see or type
 *  one. It is derived from the PIN (PBKDF2-SHA256, 100k rounds, salted with the
 *  username), so "username + PIN" signs in on a new phone. A PIN is only 5-6
 *  digits: the real protection is the lockout below and the provider's own rate
 *  limit, not secrecy of the derived value. */
export async function pinPassword(pin: string, username: string, domain = 'users.nohut.invalid'): Promise<string> {
  const material = await crypto.subtle.importKey('raw', new TextEncoder().encode(`nohut-pin-v1|${pin}`), 'PBKDF2', false, ['deriveBits']);
  const bits = await crypto.subtle.deriveBits(
    { name: 'PBKDF2', hash: 'SHA-256', iterations: 100_000, salt: new TextEncoder().encode(`nohut-login|${username}|${domain}`) },
    material, 256);
  return btoa(String.fromCharCode(...new Uint8Array(bits))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function readCookie(request: Request): string | null {
  for (const part of (request.headers.get('Cookie') ?? '').split(';')) {
    const [k, ...v] = part.trim().split('=');
    if (k === COOKIE) {
      const value = decodeURIComponent(v.join('='));
      return value.length > 0 && value.length <= 2048 ? value : null;
    }
  }
  return null;
}

/** Sends a provider/database error code through only when it is a known one. */
const PUBLIC_CODES = new Set([
  'password_required', 'weak_pin', 'session_revoked', 'device_revoked', 'client_not_allowed',
  'inactive', 'unknown_user', 'mfa_required', 'invalid_pin', 'locked', 'invalid_code',
  'device_in_use', 'device_approval_required',
]);

/** Same rule as nohut_private.set_pin: any 5 digits (owner 2026-12-19:
 *  simple PINs such as 12345 are allowed; wrong-PIN lockout still applies). */
export function weakPin(pin: string): boolean {
  return !/^[0-9]{5}$/.test(pin);
}

export class LoginBff {
  // Cloudflare Workers refuse `fetch` called as a method of another object
  // ("Illegal invocation"), which made every Supabase call fail with 502.
  private fetcher: Fetcher;
  constructor(
    private env: BffEnv,
    fetcher: Fetcher = fetch,
    private throttle = new Throttle(),
  ) {
    this.fetcher = (input, init) => fetcher(input, init);
  }

  private get base(): string {
    const url = (this.env.SUPABASE_URL ?? '').trim();
    if (!/^https:\/\/[a-z0-9-]+\.supabase\.co$/.test(url)) throw new BffError(503, 'not_configured');
    return url;
  }
  private get key(): string {
    const k = (this.env.SUPABASE_PUBLISHABLE_KEY ?? '').trim();
    if (k.length < 20) throw new BffError(503, 'not_configured');
    return k;
  }
  private email(username: string): string {
    const domain = (this.env.NOHUT_LOGIN_DOMAIN ?? 'users.nohut.invalid').trim().toLowerCase();
    return `${username}@${domain}`;
  }

  private async auth(path: string, body: unknown, bearer?: string, method = 'POST'): Promise<any> {
    const res = await this.fetcher(`${this.base}/auth/v1/${path}`, {
      method,
      headers: { apikey: this.key, 'Content-Type': 'application/json',
        ...(bearer ? { Authorization: `Bearer ${bearer}` } : {}) },
      body: method === 'GET' ? undefined : JSON.stringify(body ?? {}),
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new BffError(res.status === 429 ? 429 : 401, res.status === 429 ? 'too_many_attempts' : 'invalid_credentials');
    return data;
  }

  private async rpc(fn: string, args: Record<string, unknown>, access: string): Promise<any> {
    const res = await this.fetcher(`${this.base}/rest/v1/rpc/${fn}`, {
      method: 'POST',
      headers: { apikey: this.key, ...(access ? { Authorization: `Bearer ${access}` } : {}), 'Content-Type': 'application/json' },
      body: JSON.stringify(args),
    });
    const text = await res.text();
    const data = text ? JSON.parse(text) : null;
    if (!res.ok) {
      const code = typeof data?.message === 'string' && PUBLIC_CODES.has(data.message) ? data.message : 'request_failed';
      throw new BffError(res.status === 401 ? 401 : 403, code);
    }
    return data;
  }

  private async whoami(access: string, deviceId: string, client: string) {
    const w = await this.rpc('nohut_whoami', { p_device_id: deviceId, p_client: client }, access);
    if (w?.status !== 'ok') throw new BffError(401, PUBLIC_CODES.has(w?.status) ? w.status : 'session_revoked');
    return w;
  }

  /** Entry point for /api/auth/:action. */
  async handle(request: Request, action: string): Promise<Response> {
    try {
      if (request.method !== 'POST') throw new BffError(405, 'method_not_allowed');
      const origin = request.headers.get('Origin');
      if (!origin || origin !== new URL(request.url).origin) throw new BffError(403, 'bad_origin');
      if (!(request.headers.get('Content-Type') ?? '').startsWith('application/json')) throw new BffError(415, 'json_required');
      const raw = await request.text();
      if (raw.length > MAX_BODY) throw new BffError(413, 'too_large');
      let body: Record<string, unknown>;
      try { body = raw ? JSON.parse(raw) : {}; } catch { throw new BffError(400, 'bad_request'); }
      if (typeof body !== 'object' || body === null || Array.isArray(body)) throw new BffError(400, 'bad_request');
      const deviceId = String(body.deviceId ?? '');
      const client = String(body.client ?? '');
      if (!UUID.test(deviceId) || !CLIENTS.has(client)) throw new BffError(400, 'bad_request');
      const ip = request.headers.get('CF-Connecting-IP') ?? 'unknown';
      if (action === 'join' || action === 'join-status') body.label = deviceLabel(request, body.label);
      switch (action) {
        case 'login': return await this.login(body, deviceId, client, ip);
        case 'owner-login': return await this.ownerLogin(body, deviceId, client, ip);
        case 'unlock': return await this.unlock(request, body, deviceId, client, ip);
        case 'renew': return await this.renew(request, deviceId, client);
        case 'account': return await this.account(request, body, deviceId, client, ip);
        case 'pin': return await this.setPin(request, body, deviceId, client, ip);
        case 'mfa': return await this.mfa(request, body, deviceId, client, ip);
        case 'activate': return await this.activate(body, deviceId, client, ip);
        case 'check': return await this.check(body, client, ip);
        case 'join': return await this.join(body, deviceId, client, ip);
        case 'join-status': return await this.joinStatus(request, body, deviceId, client, ip);
        case 'logout': return await this.logout(request, deviceId);
        default: throw new BffError(404, 'not_found');
      }
    } catch (e) {
      if (e instanceof BffError) {
        const clear = e.code === 'session_revoked' || e.code === 'device_revoked' || e.code === 'inactive';
        return json(e.status, { error: e.code }, clear ? clearCookie() : undefined);
      }
      return json(502, { error: 'unavailable' });
    }
  }

  private async passwordTokens(username: string, password: string, ip: string, email?: string): Promise<Tokens> {
    const key = `${ip}|${username}`;
    if (this.throttle.blocked(key) || this.throttle.blocked(`user|${username}`)) throw new BffError(429, 'too_many_attempts');
    try {
      const t = await this.auth('token?grant_type=password', { email: email ?? this.email(username), password });
      this.throttle.clear(key);
      return t as Tokens;
    } catch (e) {
      this.throttle.fail(key);
      this.throttle.fail(`user|${username}`);
      throw e;
    }
  }

  private ownerAlias(input: string): boolean {
    const normalize = (s: string) => s.trim().normalize('NFC').toLowerCase();
    const alias = this.env.NOHUT_OWNER_USERNAME ?? '';
    const local = this.env.NOHUT_OWNER_LOCAL_USERNAME ?? '';
    return !!alias && (normalize(input) === normalize(alias) ||
        (!!local && normalize(input) === normalize(local)));
  }

  /** Existing owner: new device requires existing strong provider password
   *  and TOTP. Daily unlock uses the device PIN, never the provider password.
   *  The UUID and aliases are explicitly configured, not supplied by clients. */
  private async ownerLogin(body: Record<string, unknown>, deviceId: string, client: string, ip: string) {
    const alias = this.env.NOHUT_OWNER_USERNAME ?? '';
    const email = this.env.NOHUT_OWNER_EMAIL ?? '';
    const uid = this.env.NOHUT_OWNER_USER_ID ?? '';
    if (!USERNAME.test(alias) || !email.includes('@') || !UUID.test(uid))
      throw new BffError(503, 'not_configured');
    const password = String(body.password ?? '');
    const code = String(body.code ?? '');
    const pin = String(body.pin ?? '');
    // The owner's own username (e.g. omer1) also opens this form; the
    // account is still checked against NOHUT_OWNER_USER_ID below.
    const named = String(body.username ?? '').trim().toLowerCase();
    const ownerName = this.ownerAlias(named) || (USERNAME.test(named) &&
      String((await this.anonRpc('nohut_link_username_status', { p_username: named }).catch(() => null))?.status) === 'owner');
    if (client !== 'yonetici' || !ownerName ||
        !password || password.length > 512 || !/^[0-9]{6}$/.test(code) || !/^[0-9]{5}$/.test(pin))
      throw new BffError(401, 'invalid_credentials');
    const throttleKey = 'owner-login|' + alias;
    if (this.throttle.blocked(throttleKey) || this.throttle.blocked(throttleKey + '|' + ip))
      throw new BffError(429, 'too_many_attempts');
    let access = '';
    try {
      const t = await this.auth('token?grant_type=password', { email, password });
      access = t.access_token;
      if (typeof access !== 'string' || !access) throw new BffError(401, 'invalid_credentials');
      const u = await this.auth('user', undefined, access, 'GET');
      if (u?.id !== uid) throw new BffError(403, 'invalid_credentials');
      const factor = (Array.isArray(u?.factors) ? u.factors : [])
        .find((f: any) => f?.factor_type === 'totp' && f?.status === 'verified');
      if (typeof factor?.id !== 'string') throw new BffError(403, 'mfa_not_enrolled');
      const challenge = await this.auth('factors/' + encodeURIComponent(factor.id) + '/challenge', {}, access);
      const verified = await this.auth('factors/' + encodeURIComponent(factor.id) + '/verify',
        { challenge_id: challenge.id, code }, access);
      access = verified.access_token;
      if (typeof access !== 'string' || !access || typeof verified.refresh_token !== 'string')
        throw new BffError(401, 'invalid_credentials');
      // Register only the configured provider UUID, and check database-derived
      // owner role and aal2 before issuing any session to the caller. The
      // username is not compared: the owner may have changed it in the app.
      const checked = await this.auth('user', undefined, access, 'GET');
      if (checked?.id !== uid) throw new BffError(403, 'invalid_credentials');
      await this.rpc('nohut_register_device', { p_device_id: deviceId, p_client: client, p_label: String(body.label ?? '').slice(0,60) }, access);
      const w = await this.whoami(access, deviceId, client);
      if (w.is_owner !== true || w.mfa !== true)
        throw new BffError(403, 'invalid_credentials');
      await this.rpc('nohut_set_pin', { p_device_id: deviceId, p_pin: pin }, access);
      const ready = await this.whoami(access, deviceId, client);
      if (ready.is_owner !== true || ready.mfa !== true || ready.has_pin !== true)
        throw new BffError(403, 'invalid_credentials');
      this.throttle.clear(throttleKey);
      this.throttle.clear(throttleKey + '|' + ip);
      return json(200, { session: ready, accessToken: access, expiresIn: verified.expires_in ?? 3600 }, setCookie(verified.refresh_token));
    } catch (e) {
      this.throttle.fail(throttleKey);
      this.throttle.fail(throttleKey + '|' + ip);
      if (access) await this.auth('logout?scope=local', {}, access).catch(() => undefined);
      throw e;
    }
  }

  /** Username + PIN (first login on a phone, or re-login). Registers this
   *  device and sets its daily PIN to the same value, then returns the session. */
  private async login(body: Record<string, unknown>, deviceId: string, client: string, ip: string) {
    const username = String(body.username ?? '').trim().toLowerCase();
    const pin = String(body.pin ?? '');
    if (this.ownerAlias(username)) throw new BffError(401, 'owner_setup_required');
    if (!USERNAME.test(username) || !/^[0-9]{5,6}$/.test(pin)) throw new BffError(401, 'invalid_credentials');
    const t = await this.passwordTokens(username, await this.derive(pin, username), ip);
    const label = String(body.label ?? '').slice(0, 60);
    await this.rpc('nohut_register_device', { p_device_id: deviceId, p_client: client, p_label: label }, t.access_token);
    // The session came from a fresh sign-in, which is what the database wants
    // before it accepts a device PIN.
    await this.rpc('nohut_set_pin', { p_device_id: deviceId, p_pin: pin }, t.access_token);
    const w = await this.whoami(t.access_token, deviceId, client);
    return json(200, { session: w, accessToken: t.access_token, expiresIn: t.expires_in ?? 3600 }, setCookie(t.refresh_token));
  }

  private derive(pin: string, username: string): Promise<string> {
    return pinPassword(pin, username, (this.env.NOHUT_LOGIN_DOMAIN ?? 'users.nohut.invalid').trim().toLowerCase());
  }

  /** First activation (İlk Aktivasyon): the owner-issued 6-character code binds a
   *  NEW provider account to an existing employee. The account is created with
   *  the publishable key (self sign-up); it has no access until the database
   *  accepts the code, and every failure is counted server-side. */
  private async activate(body: Record<string, unknown>, deviceId: string, client: string, ip: string) {
    const username = String(body.username ?? '').trim().toLowerCase();
    const code = String(body.code ?? '').trim().toUpperCase();
    const pin = String(body.pin ?? '');
    if (this.ownerAlias(username)) throw new BffError(403, 'owner_setup_required');
    if (!USERNAME.test(username) || !/^[A-Z0-9]{6}$/.test(code)) throw new BffError(400, 'bad_request');
    if (!/^[0-9]{5}$/.test(pin)) throw new BffError(400, 'weak_pin');
    const password = await this.derive(pin, username);
    const key = `act|${ip}|${username}`;
    if (this.throttle.blocked(key)) throw new BffError(429, 'too_many_attempts');
    let t: Tokens;
    try {
      t = await this.auth('signup', { email: this.email(username), password });
      if (typeof t?.access_token !== 'string' || typeof t?.refresh_token !== 'string') throw new BffError(503, 'signup_not_available');
    } catch (e) {
      if (e instanceof BffError && e.code === 'signup_not_available') throw e;
      // Account exists (an earlier attempt lost its answer): the same password signs in.
      t = await this.passwordTokens(username, password, ip);
    }
    const verdict = await this.rpc('nohut_activate_account', {
      p_username: username, p_code: code, p_device_id: deviceId, p_client: client, p_pin: pin,
      p_device_label: String(body.label ?? '').slice(0, 60),
    }, t.access_token);
    if (verdict?.status === 'too_many_attempts') throw new BffError(429, 'too_many_attempts');
    if (verdict?.status !== 'activated') {
      this.throttle.fail(key);
      await this.auth('logout', {}, t.access_token).catch(() => undefined);
      throw new BffError(403, 'invalid_activation');
    }
    this.throttle.clear(key);
    const w = await this.whoami(t.access_token, deviceId, client);
    return json(200, { session: w, accessToken: t.access_token, expiresIn: t.expires_in ?? 3600 }, setCookie(t.refresh_token));
  }

  /** One app for everyone (owner 2026-12-18): username + PIN. A known
   *  member signs in at once. A new username gets a provider account with
   *  no access and a link request that the Nohut POS or a signed-in Yönetici
   *  phone approves; until then the phone gets 202 {pending} and polls
   *  join-status with the refresh cookie (no password grant per poll). */
  private async join(body: Record<string, unknown>, deviceId: string, client: string, ip: string) {
    const username = String(body.username ?? '').trim().toLowerCase();
    const pin = String(body.pin ?? '');
    if (!USERNAME.test(username)) throw new BffError(400, 'invalid_username');
    if (weakPin(pin)) throw new BffError(400, 'weak_pin');
    const password = await this.derive(pin, username);
    // Owner 2026-12-20: a Yönetici or the owner on a new device waits for
    // "Onayla" on the Nohut POS and then types the code the POS shows. No
    // password / TOTP form. A trusted device signs in at once.
    const known = await this.anonRpc('nohut_link_username_status', { p_username: username });
    const kstatus = String(known?.status ?? '');
    if (kstatus === 'owner' || (kstatus === 'member' && known?.role === 'Yönetici')) {
      const email = kstatus === 'owner' ? this.ownerEmail() : undefined;
      const d = await this.deviceRequest(username, password, body, deviceId, client);
      if (d) return d;
      const t = await this.passwordTokens(username, password, ip, email);
      return this.afterLink(t, pin, body, deviceId, client, email !== undefined);
    }
    if (this.ownerAlias(username)) throw new BffError(401, 'owner_setup_required');
    let t: Tokens;
    try {
      t = await this.passwordTokens(username, password, ip);
    } catch (e) {
      if (!(e instanceof BffError) || e.status !== 401) throw e;
      // Owner 2026-12-20: an existing account whose PIN did not match must
      // never get a second account with the same name (omer1 is the owner's
      // account; a duplicate could not be approved and the phone waited).
      const known = await this.anonRpc('nohut_link_username_status', { p_username: username });
      const status = String(known?.status ?? '');
      if (status === 'owner') throw new BffError(401, 'owner_setup_required');
      if (status === 'member' || status === 'inactive') throw new BffError(401, 'invalid_credentials');
      if (status !== 'new' && status !== 'pending') throw new BffError(503, 'unavailable');
      const created = await this.anonRpc('nohut_link_create_account', { p_username: username, p_password: password });
      if (created === 'too_many_attempts') throw new BffError(429, 'too_many_attempts');
      // 'taken': the username exists and this PIN is not its PIN.
      if (created !== 'created') throw new BffError(401, 'invalid_credentials');
      t = await this.passwordTokens(username, password, ip);
    }
    return this.afterLink(t, pin, body, deviceId, client);
  }

  /** The owner's provider e-mail (configured, never from the client). */
  private ownerEmail(): string {
    const email = this.env.NOHUT_OWNER_EMAIL ?? '';
    if (!email.includes('@')) throw new BffError(503, 'not_configured');
    return email;
  }

  /** null: this device is already trusted, sign in normally. Otherwise the
   *  202/403 answer for the phone (it then polls join-status with device:true). */
  private async deviceRequest(username: string, password: string, body: Record<string, unknown>,
      deviceId: string, client: string): Promise<Response | null> {
    const d = await this.anonRpc('nohut_device_request', {
      p_username: username, p_device_id: deviceId, p_client: client,
      p_label: String(body.label ?? '').slice(0, 60), p_password: password,
    });
    return this.deviceVerdict(String(d?.status ?? ''));
  }

  private deviceVerdict(status: string): Response | null {
    switch (status) {
      case 'trusted': case 'not_required': case 'confirmed': return null;
      case 'pending': return json(202, { pending: true, device: true });
      case 'code_required': return json(202, { pending: true, device: true, codeRequired: true });
      case 'wrong_code': return json(403, { error: 'wrong_code' });
      case 'rejected': return json(403, { error: 'link_rejected' });
      case 'expired': case 'not_found': return json(403, { error: 'code_expired' });
      case 'too_many_attempts': throw new BffError(429, 'too_many_attempts');
      case 'unknown': throw new BffError(401, 'invalid_credentials');
      default: throw new BffError(503, 'unavailable');
    }
  }

  private async joinStatus(request: Request, body: Record<string, unknown>, deviceId: string, client: string, ip: string) {
    const pin = String(body.pin ?? '');
    const username = String(body.username ?? '').trim().toLowerCase();
    if (!USERNAME.test(username) || weakPin(pin)) throw new BffError(400, 'bad_request');
    if (body.device === true) {
      // Device approval (Yönetici / owner): no session until the POS code.
      const code = String(body.code ?? '').trim();
      if (code && !/^[0-9]{6}$/.test(code)) return json(403, { error: 'wrong_code' });
      const password = await this.derive(pin, username);
      const r = await this.anonRpc('nohut_device_request_status', {
        p_username: username, p_device_id: deviceId, p_password: password, p_code: code || null,
      });
      const answer = this.deviceVerdict(String(r?.status ?? ''));
      if (answer) return answer;
      const known = await this.anonRpc('nohut_link_username_status', { p_username: username });
      const email = String(known?.status ?? '') === 'owner' ? this.ownerEmail() : undefined;
      const t = await this.passwordTokens(username, password, ip, email);
      return this.afterLink(t, pin, body, deviceId, client, email !== undefined);
    }
    const refresh = readCookie(request);
    if (!refresh) throw new BffError(401, 'auth_required');
    let t: Tokens;
    try { t = await this.auth('token?grant_type=refresh_token', { refresh_token: refresh }); }
    catch { return json(401, { error: 'auth_required' }, clearCookie()); }
    const link = await this.rpc('nohut_link_request', { p_client: client, p_label: String(body.label ?? '').slice(0, 60) }, t.access_token);
    if (link?.status !== 'approved') return this.linkVerdict(link, t);
    // Approved: one fresh username + PIN sign-in, then the usual device + PIN.
    const fresh = await this.passwordTokens(username, await this.derive(pin, username), ip);
    return this.afterLink(fresh, pin, body, deviceId, client);
  }

  private async afterLink(t: Tokens, pin: string, body: Record<string, unknown>, deviceId: string, client: string,
      owner = false) {
    const label = String(body.label ?? '').slice(0, 60);
    // The owner signs in with the provider e-mail (not @users.nohut.invalid),
    // so nohut_link_request refuses them (not_authenticated, 403) although the
    // owner is already a member; the POS code has just approved this device.
    if (!owner) {
      const link = await this.rpc('nohut_link_request', { p_client: client, p_label: label }, t.access_token);
      if (link?.status !== 'approved') return this.linkVerdict(link, t);
    }
    await this.rpc('nohut_register_device', { p_device_id: deviceId, p_client: client, p_label: label }, t.access_token)
      .catch((e: unknown) => {
        // This phone id already belongs to another person: the app makes a new one.
        if (e instanceof BffError && e.code === 'device_revoked') throw new BffError(409, 'device_in_use');
        throw e;
      });
    await this.rpc('nohut_set_pin', { p_device_id: deviceId, p_pin: pin }, t.access_token);
    const w = await this.whoami(t.access_token, deviceId, client);
    return json(200, { session: w, accessToken: t.access_token, expiresIn: t.expires_in ?? 3600 }, setCookie(t.refresh_token));
  }

  private linkVerdict(link: any, t: Tokens): Response {
    const status = String(link?.status ?? '');
    if (status === 'pending') return json(202, { pending: true }, setCookie(t.refresh_token));
    if (status === 'rejected') return json(403, { error: 'link_rejected' }, clearCookie());
    if (status === 'inactive') return json(403, { error: 'inactive' }, clearCookie());
    if (status === 'too_many_attempts') throw new BffError(429, 'too_many_attempts');
    throw new BffError(503, 'unavailable');
  }

  /** Is this username a member (and of which role), waiting, or new? No
   *  session, no account is created. The owner name gets 'owner'. */
  private async check(body: Record<string, unknown>, client: string, ip: string) {
    const username = String(body.username ?? '').trim().toLowerCase();
    if (!USERNAME.test(username)) return json(200, { status: 'invalid' });
    const key = `check|${ip}`;
    if (checkThrottle.blocked(key)) throw new BffError(429, 'too_many_attempts');
    checkThrottle.fail(key);
    if (this.ownerAlias(username)) return json(200, { status: 'owner' });
    const r = await this.anonRpc('nohut_link_username_status', { p_username: username });
    if (!['member', 'owner', 'inactive', 'pending', 'new', 'invalid'].includes(r?.status)) throw new BffError(503, 'unavailable');
    const status = r.status;
    const role = status === 'member' && typeof r?.role === 'string' ? r.role : undefined;
    void client;
    return json(200, role ? { status, role } : { status });
  }

  /** Publishable-key-only RPC (no user yet). */
  private async anonRpc(fn: string, args: Record<string, unknown>): Promise<any> {
    return this.rpc(fn, args, '');
  }

  /** Reopen or idle unlock: PIN before token. The refresh token is rotated
   *  either way; the access token is released only after the PIN is ok. */
  private async unlock(request: Request, body: Record<string, unknown>, deviceId: string, client: string, ip: string) {
    const refresh = readCookie(request);
    if (!refresh) throw new BffError(401, 'auth_required');
    const pin = String(body.pin ?? '');
    if (!/^[0-9]{5,6}$/.test(pin)) throw new BffError(400, 'invalid_pin');
    if (this.throttle.blocked(`pin|${ip}|${deviceId}`)) throw new BffError(429, 'too_many_attempts');
    let t: Tokens;
    try { t = await this.auth('token?grant_type=refresh_token', { refresh_token: refresh }); }
    catch { return json(401, { error: 'auth_required' }, clearCookie()); }
    const rotated = setCookie(t.refresh_token);
    const verdict = await this.rpc('nohut_verify_pin', { p_device_id: deviceId, p_pin: pin }, t.access_token);
    if (verdict === 'ok') {
      this.throttle.clear(`pin|${ip}|${deviceId}`);
      const w = await this.whoami(t.access_token, deviceId, client);
      return json(200, { session: w, accessToken: t.access_token, expiresIn: t.expires_in ?? 3600 }, rotated);
    }
    if (verdict === 'wrong') {
      this.throttle.fail(`pin|${ip}|${deviceId}`);
      return json(403, { error: 'invalid_pin' }, rotated);
    }
    // 'locked' (5th wrong PIN cleared it) or 'no_pin': username + PIN sign-in again.
    await this.auth('logout', {}, t.access_token).catch(() => undefined);
    return json(403, { error: 'password_required' }, clearCookie());
  }

  /** Owner 2026-12-22: an open browser page stays signed in without a new PIN.
   *  Needs BOTH the HttpOnly cookie and this page's access token, still valid:
   *  only a page that passed the PIN has one. A page opened later has none
   *  and asks for the PIN. */
  private async renew(request: Request, deviceId: string, client: string) {
    const access = (request.headers.get('Authorization') ?? '').replace(/^Bearer /, '');
    const refresh = readCookie(request);
    if (access.length < 20 || !refresh) throw new BffError(403, 'renew_refused');
    const me = await this.whoami(access, deviceId, client);
    let t: Tokens;
    try { t = await this.auth('token?grant_type=refresh_token', { refresh_token: refresh }); }
    catch { throw new BffError(403, 'renew_refused'); }
    const w = await this.whoami(t.access_token, deviceId, client).catch(() => null);
    // Another tab may have signed in as somebody else on this browser.
    if (!w || w.username !== me.username) return json(403, { error: 'renew_refused' }, setCookie(t.refresh_token));
    return json(200, { session: w, accessToken: t.access_token, expiresIn: t.expires_in ?? 3600 }, setCookie(t.refresh_token));
  }

  /** Owner 2026-12-22: change the PIN and / or the username from the phone.
   *  Always needs the CURRENT PIN. The database changes the sign-in name, the
   *  credential and the PIN of every phone of this person in one step. */
  private async account(request: Request, body: Record<string, unknown>, deviceId: string, client: string, ip: string) {
    const access = (request.headers.get('Authorization') ?? '').replace(/^Bearer /, '');
    if (access.length < 20) throw new BffError(401, 'auth_required');
    const current = String(body.currentPin ?? '');
    const pin = String(body.pin ?? '') || current;
    if (weakPin(current)) throw new BffError(403, 'invalid_pin');
    if (weakPin(pin)) throw new BffError(400, 'weak_pin');
    const me = await this.whoami(access, deviceId, client);
    const old = String(me.username), owner = me.is_owner === true;
    const username = String(body.username ?? '').trim().toLowerCase() || old;
    if (!USERNAME.test(username)) throw new BffError(400, 'invalid_username');
    if (username !== old && !owner && this.ownerAlias(username)) throw new BffError(409, 'username_taken');
    // A wrong current PIN keeps the session: 403, so the form stays open.
    const t = await this.passwordTokens(old, await this.derive(current, old), ip, owner ? this.ownerEmail() : undefined)
      .catch((e: unknown) => {
        if (e instanceof BffError && e.status === 401) throw new BffError(403, 'invalid_pin');
        throw e;
      });
    await this.rpc('nohut_register_device', { p_device_id: deviceId, p_client: client, p_label: String(body.label ?? '').slice(0, 60) }, t.access_token);
    const r = await this.rpc('nohut_change_login', {
      p_device_id: deviceId, p_username: username, p_password: await this.derive(pin, username), p_pin: pin,
    }, t.access_token);
    if (r?.status === 'taken') throw new BffError(409, 'username_taken');
    if (r?.status !== 'ok') throw new BffError(400, 'invalid_username');
    const w = await this.whoami(t.access_token, deviceId, client);
    return json(200, { session: w, accessToken: t.access_token, expiresIn: t.expires_in ?? 3600 }, setCookie(t.refresh_token));
  }

  /** Set or replace the PIN. Replacing needs the CURRENT PIN: the BFF signs in
   *  again with it (fresh `amr` stamp the database checks) and, because the PIN
   *  is also the account credential, changes the provider password to match. */
  private async setPin(request: Request, body: Record<string, unknown>, deviceId: string, client: string, ip: string) {
    const access = (request.headers.get('Authorization') ?? '').replace(/^Bearer /, '');
    if (access.length < 20) throw new BffError(401, 'auth_required');
    const pin = String(body.pin ?? '');
    if (!/^[0-9]{5,6}$/.test(pin)) throw new BffError(400, 'weak_pin');
    let token = access, cookie: string | undefined;
    if (body.currentPin != null) {
      const w = await this.whoami(access, deviceId, client);
      const username = String(w.username);
      if (this.ownerAlias(username)) throw new BffError(403, 'owner_setup_required');
      // A wrong current PIN keeps the session: 403, so the page stays on the form.
      const t = await this.passwordTokens(username, await this.derive(String(body.currentPin), username), ip).catch((e: unknown) => {
        if (e instanceof BffError && e.status === 401) throw new BffError(403, 'invalid_credentials');
        throw e;
      });
      await this.auth('user', { password: await this.derive(pin, username) }, t.access_token, 'PUT');
      await this.rpc('nohut_register_device', { p_device_id: deviceId, p_client: client, p_label: null }, t.access_token);
      token = t.access_token;
      cookie = setCookie(t.refresh_token);
    }
    await this.rpc('nohut_set_pin', { p_device_id: deviceId, p_pin: pin }, token);
    return json(200, { ok: true, ...(token !== access ? { accessToken: token } : {}) }, cookie);
  }

  /** Owner TOTP: raises the session to aal2 (owner administration). */
  private async mfa(request: Request, body: Record<string, unknown>, deviceId: string, client: string, ip: string) {
    const access = (request.headers.get('Authorization') ?? '').replace(/^Bearer /, '');
    if (access.length < 20) throw new BffError(401, 'auth_required');
    const code = String(body.code ?? '');
    if (!/^[0-9]{6}$/.test(code)) throw new BffError(400, 'invalid_code');
    if (this.throttle.blocked(`mfa|${ip}|${deviceId}`)) throw new BffError(429, 'too_many_attempts');
    const user = await this.auth('user', undefined, access, 'GET');
    const factor = (Array.isArray(user?.factors) ? user.factors : [])
      .find((f: any) => f?.factor_type === 'totp' && f?.status === 'verified');
    if (!factor || typeof factor.id !== 'string') throw new BffError(403, 'mfa_not_enrolled');
    const challenge = await this.auth(`factors/${encodeURIComponent(factor.id)}/challenge`, {}, access);
    let t: Tokens;
    try {
      t = await this.auth(`factors/${encodeURIComponent(factor.id)}/verify`, { challenge_id: challenge.id, code }, access);
    } catch {
      this.throttle.fail(`mfa|${ip}|${deviceId}`);
      throw new BffError(403, 'invalid_code');
    }
    const w = await this.whoami(t.access_token, deviceId, client);
    return json(200, { session: w, accessToken: t.access_token, expiresIn: t.expires_in ?? 3600 }, setCookie(t.refresh_token));
  }

  private async logout(request: Request, deviceId: string) {
    const access = (request.headers.get('Authorization') ?? '').replace(/^Bearer /, '');
    if (access.length >= 20) {
      await this.rpc('nohut_logout', { p_device_id: deviceId }, access).catch(() => undefined);
      await this.auth('logout', {}, access).catch(() => undefined);
    }
    return json(200, { ok: true }, clearCookie());
  }
}

