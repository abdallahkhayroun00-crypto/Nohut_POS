// Phase 3B-2 Login BFF (spec §23, §24.2): same-origin Cloudflare Pages
// Functions between the web apps and Supabase Auth. The refresh token lives
// only in an HttpOnly cookie; the short-lived access token is handed to the
// page in memory, and after a reopen only once the trusted-device PIN has
// been verified on the server. Identity always comes from the provider JWT;
// the database wrappers (public.nohut_*) decide everything else.
//
// No secret is needed: only the Supabase URL and the PUBLISHABLE key.
// Accounts are signed in as `<username>@<NOHUT_LOGIN_DOMAIN>` in Supabase Auth.

import type { OwnerPinBroker } from './owner-pin-broker';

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

interface Tokens { access_token: string; refresh_token: string; expires_in?: number }

class BffError extends Error {
  constructor(readonly status: number, readonly code: string) { super(code); }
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
]);

export class LoginBff {
  constructor(
    private env: BffEnv,
    private fetcher: Fetcher = fetch,
    private throttle = new Throttle(),
    // Review-only injection. Pages production entrypoint does not supply this.
    private readonly ownerPinBroker?: OwnerPinBroker,
  ) {}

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
      headers: { apikey: this.key, Authorization: `Bearer ${access}`, 'Content-Type': 'application/json' },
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
      switch (action) {
        // Presentation capability only. Cannot authenticate or grant anything.
        // Keep the deployed legacy gate visible until both new login and
        // recovery are independently validated. Review injection alone must
        // not advertise a production-ready replacement.
        case 'capabilities': return json(200, {
          ownerPinLogin: false,
          ownerPinRecovery: false,
        });
        case 'login': return await this.login(request, body, deviceId, client, ip);
        case 'owner-login': return await this.ownerLogin(body, deviceId, client, ip);
        case 'unlock': return await this.unlock(request, body, deviceId, client, ip);
        case 'pin': return await this.setPin(request, body, deviceId, client, ip);
        case 'mfa': return await this.mfa(request, body, deviceId, client, ip);
        case 'activate': return await this.activate(body, deviceId, client, ip);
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

  private async passwordTokens(username: string, password: string, ip: string): Promise<Tokens> {
    const key = `${ip}|${username}`;
    if (this.throttle.blocked(key) || this.throttle.blocked(`user|${username}`)) throw new BffError(429, 'too_many_attempts');
    try {
      const t = await this.auth('token?grant_type=password', { email: this.email(username), password });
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
    if (client !== 'yonetici' || !this.ownerAlias(String(body.username ?? '')) ||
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
      // owner role and aal2 before issuing any session to the caller.
      const checked = await this.auth('user', undefined, access, 'GET');
      if (checked?.id !== uid) throw new BffError(403, 'invalid_credentials');
      await this.rpc('nohut_register_device', { p_device_id: deviceId, p_client: client, p_label: String(body.label ?? '').slice(0,60) }, access);
      const w = await this.whoami(access, deviceId, client);
      if (w.is_owner !== true || w.mfa !== true || w.username !== alias)
        throw new BffError(403, 'invalid_credentials');
      await this.rpc('nohut_set_pin', { p_device_id: deviceId, p_pin: pin }, access);
      const ready = await this.whoami(access, deviceId, client);
      if (ready.is_owner !== true || ready.mfa !== true || ready.username !== alias || ready.has_pin !== true)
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
  private async login(request: Request, body: Record<string, unknown>, deviceId: string, client: string, ip: string) {
    const username = String(body.username ?? '').trim().toLowerCase();
    const pin = String(body.pin ?? '');
    if (this.ownerAlias(username)) {
      if (client !== 'yonetici' || !/^[0-9]{5}$/.test(pin))
        throw new BffError(401, 'invalid_credentials');
      // A previously enrolled owner may use the normal login form as well
      // as the PIN-only gate. Never derive a provider password for an owner.
      if (!readCookie(request)) {
        if (!this.ownerPinBroker) throw new BffError(401, 'owner_setup_required');
        const result = await this.ownerPinBroker.enroll({username,pin,deviceId,client});
        if (!result.ok) throw new BffError(result.error === 'unavailable' ? 503 : 401, result.error);
        return json(200, {session:result.profile,accessToken:result.session.accessToken,
          expiresIn:result.session.expiresIn}, setCookie(result.session.refreshToken));
      }
      return this.unlock(request, body, deviceId, client, ip, true);
    }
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
      await this.auth('logout?scope=local', {}, t.access_token).catch(() => undefined);
      throw new BffError(403, 'invalid_activation');
    }
    this.throttle.clear(key);
    const w = await this.whoami(t.access_token, deviceId, client);
    return json(200, { session: w, accessToken: t.access_token, expiresIn: t.expires_in ?? 3600 }, setCookie(t.refresh_token));
  }

  private async validOwnerEntry(w: any, access: string, deviceId: string): Promise<boolean> {
    if (w.is_owner !== true || w.username !== this.env.NOHUT_OWNER_USERNAME || w.has_pin !== true) return false;
    if (w.mfa === true) return true;
    // AAL1 is not MFA. Only the review-injected path accepts the exact
    // separately verified PIN-enrolled session for routine app access.
    return !!this.ownerPinBroker && w.mfa === false &&
      await this.rpc('nohut_owner_pin_session_status',{p_device_id:deviceId},access) === 'pin_session';
  }

  /** Reopen or idle unlock: PIN before token. The refresh token is rotated
   *  either way; the access token is released only after the PIN is ok. */
  private async unlock(request: Request, body: Record<string, unknown>, deviceId: string, client: string, ip: string, requireOwner = false) {
    const refresh = readCookie(request);
    if (!refresh) throw new BffError(401, 'auth_required');
    const pin = String(body.pin ?? '');
    if (!/^[0-9]{5,6}$/.test(pin)) throw new BffError(400, 'invalid_pin');
    if (this.throttle.blocked(`pin|${ip}|${deviceId}`)) throw new BffError(429, 'too_many_attempts');
    let t: Tokens;
    try { t = await this.auth('token?grant_type=refresh_token', { refresh_token: refresh }); }
    catch { return json(401, { error: 'auth_required' }, clearCookie()); }
    const rotated = setCookie(t.refresh_token);
    // Before consuming a PIN attempt, bind the cookie to the configured
    // owner and current device. A staff cookie must not unlock an owner.
    if (requireOwner) {
      try {
        const provider = await this.auth('user', undefined, t.access_token, 'GET');
        const owner = await this.whoami(t.access_token, deviceId, client);
        if (provider?.id !== this.env.NOHUT_OWNER_USER_ID ||
            !await this.validOwnerEntry(owner,t.access_token,deviceId)) {
          return json(403, { error: 'invalid_credentials' }, rotated);
        }
      } catch {
        return json(403, { error: 'invalid_credentials' }, rotated);
      }
    }
    const verdict = await this.rpc('nohut_verify_pin', { p_device_id: deviceId, p_pin: pin }, t.access_token);
    if (verdict === 'ok') {
      this.throttle.clear(`pin|${ip}|${deviceId}`);
      const w = await this.whoami(t.access_token, deviceId, client);
      if ((requireOwner || w.is_owner === true) && !await this.validOwnerEntry(w,t.access_token,deviceId))
        return json(403, { error: 'invalid_credentials' }, rotated);
      return json(200, { session: w, accessToken: t.access_token, expiresIn: t.expires_in ?? 3600 }, rotated);
    }
    if (verdict === 'wrong') {
      this.throttle.fail(`pin|${ip}|${deviceId}`);
      return json(403, { error: 'invalid_pin' }, rotated);
    }
    // 'locked' (5th wrong PIN cleared it) or 'no_pin': username + PIN sign-in again.
    await this.auth('logout?scope=local', {}, t.access_token).catch(() => undefined);
    return json(403, { error: 'password_required' }, clearCookie());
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
      await this.auth('logout?scope=local', {}, access).catch(() => undefined);
    }
    return json(200, { ok: true }, clearCookie());
  }
}
