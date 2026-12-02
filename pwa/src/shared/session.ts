// Browser side of the login BFF (/api/auth/*). The refresh token never reaches
// this code (HttpOnly cookie); the short-lived access token lives in memory only.
// Only a random device id and a "this browser has a session" flag are kept in
// localStorage (per-viewer convenience; the page works without it).
import type { Client } from './permissions';

export interface SessionInfo {
  status: string;
  username?: string;
  role?: string;
  is_owner?: boolean;
  has_pin?: boolean;
  grants?: string[];
  employee_id?: number;
  permission_version?: number;
}

export type AuthResult =
  | { ok: true; session: SessionInfo; accessToken: string; expiresIn: number }
  | { ok: false; error: string; status: number };

const DEVICE_KEY = 'nohut.device';
const FLAG_KEY = 'nohut.hasSession';

function store(): Storage | null {
  try { return globalThis.localStorage ?? null; } catch { return null; }
}

export function deviceId(): string {
  const s = store();
  try {
    const have = s?.getItem(DEVICE_KEY);
    if (have && /^[0-9a-f-]{36}$/.test(have)) return have;
  } catch { /* fall through */ }
  const id = crypto.randomUUID();
  try { s?.setItem(DEVICE_KEY, id); } catch { /* memory only */ }
  return id;
}

export const hasStoredSession = (): boolean => {
  try { return store()?.getItem(FLAG_KEY) === '1'; } catch { return false; }
};
const setFlag = (on: boolean) => {
  try { on ? store()?.setItem(FLAG_KEY, '1') : store()?.removeItem(FLAG_KEY); } catch { /* ignore */ }
};

export const authErrors: Record<string, string> = {
  invalid_credentials: 'Giriş bilgileri hatalı.',
  owner_setup_required: 'Yeni yönetici cihazı için sahip doğrulamasını kullanın.',
  mfa_not_enrolled: 'Önce Windows üzerinden bulut doğrulamasını kurun.',
  invalid_activation: 'Aktivasyon kodu geçersiz, süresi dolmuş, iptal edilmiş veya kilitlenmiş. Windows yöneticisinden geçerli yeni kod isteyin.',
  too_many_attempts: 'Çok fazla deneme. Bir süre sonra tekrar deneyin.',
  weak_pin: 'PIN 5 haneli rakam olmalı.',
  invalid_pin: 'PIN hatalı.',
  password_required: 'PIN kilitlendi. Kullanıcı adı ve PIN ile yeniden giriş yapın.',
  auth_required: 'Oturum bitti. Yeniden giriş yapın.',
  inactive: 'Hesabınız devre dışı. İşletme sahibine başvurun.',
  signup_not_available: 'Hesap oluşturma şu an kapalı. Yöneticiye bildirin.',
  not_configured: 'Bulut bağlantısı yapılandırılmadı.',
  bad_request: 'Girilen bilgiler geçersiz.',
  unavailable: 'Sunucuya ulaşılamadı. Bağlantıyı kontrol edin.',
};
export const authMessage = (code: string) => authErrors[code] ?? 'İşlem tamamlanamadı.';

export function validNewOwnerPin(pin: string): boolean {
  return /^[0-9]{5}$/.test(pin) && !/^(.)\1{4}$/.test(pin) &&
    !'0123456789'.includes(pin) && !'9876543210'.includes(pin) &&
    !['12121','10101','11211','12321','69696','13579','24680'].includes(pin);
}

export interface LoginCapabilities {
  ownerPinLogin: boolean;
  ownerPinRecovery: boolean;
  /** Review-only UI flag. A live server must not advertise it before secure enrollment exists. */
  ownerDeviceConfirmation?: boolean;
}
export const legacyLoginCapabilities: LoginCapabilities = {ownerPinLogin:false,ownerPinRecovery:false};

export class SessionClient {
  private access = '';
  constructor(private client: Client, private fetcher: typeof fetch = (...a) => fetch(...a), private base = '/api/auth') {}

  get accessToken() { return this.access; }

  /** Presentation only; an unavailable or older server keeps the existing flow. */
  async loginCapabilities(): Promise<LoginCapabilities> {
    if (this.client !== 'yonetici') return legacyLoginCapabilities;
    try {
      const res = await this.fetcher(this.base+'/capabilities',{
        method:'POST',credentials:'same-origin',
        headers:{'Content-Type':'application/json'},
        body:JSON.stringify({deviceId:deviceId(),client:this.client}),
      });
      if (!res.ok) return legacyLoginCapabilities;
      const data = await res.json() as Record<string,unknown>;
      return {ownerPinLogin:data.ownerPinLogin===true,ownerPinRecovery:data.ownerPinRecovery===true,
        ...(data.ownerDeviceConfirmation===true ? {ownerDeviceConfirmation:true} : {})};
    } catch { return legacyLoginCapabilities; }
  }

  private async call(action: string, body: Record<string, unknown>, bearer = ''): Promise<AuthResult> {
    try {
      const res = await this.fetcher(`${this.base}/${action}`, {
        method: 'POST',
        credentials: 'same-origin',
        headers: { 'Content-Type': 'application/json', ...(bearer ? { Authorization: `Bearer ${bearer}` } : {}) },
        body: JSON.stringify({ deviceId: deviceId(), client: this.client, ...body }),
      });
      const data = (await res.json().catch(() => ({}))) as Record<string, any>;
      if (!res.ok) {
        if (data.error === 'session_revoked' || data.error === 'device_revoked' || data.error === 'password_required' || data.error === 'auth_required' || data.error === 'inactive') {
          this.access = '';
          setFlag(false);
        }
        return { ok: false, error: String(data.error ?? 'unavailable'), status: res.status };
      }
      // A successful HTTP status alone is not an authenticated session.
      // PIN updates and logout are acknowledgements, not sign-in responses.
      if (action === 'pin' || action === 'logout') {
        if (data.ok !== true) return { ok: false, error: 'unavailable', status: res.status };
        if (action === 'pin' && typeof data.accessToken === 'string' && data.accessToken.trim()) {
          this.access = data.accessToken;
          setFlag(true);
        }
        return { ok: true, session: { status: 'ok' }, accessToken: this.access, expiresIn: 0 };
      }
      const expiry = Number(data.expiresIn ?? 3600);
      if (typeof data.accessToken !== 'string' || !data.accessToken.trim() ||
          !data.session || data.session.status !== 'ok' || !Number.isFinite(expiry) || expiry <= 0) {
        this.access = '';
        setFlag(false);
        return { ok: false, error: 'unavailable', status: res.status };
      }
      this.access = data.accessToken;
      setFlag(true);
      return { ok: true, session: data.session as SessionInfo, accessToken: data.accessToken, expiresIn: expiry };
    } catch {
      return { ok: false, error: 'unavailable', status: 0 };
    }
  }

  /** First login on a phone or re-login: username + PIN. No password exists. */
  login(username: string, pin: string) { return this.call('login', { username, pin, label: label() }); }
  ownerLogin(username: string, password: string, code: string, pin: string) {
    return this.call('owner-login', { username, password, code, pin, label: label() });
  }
  /** Recovery is a separate action and never signs the browser in. */
  async recoverOwnerPin(username: string, code: string, pin: string): Promise<{ok:true}|{ok:false;error:string}> {
    if (this.client !== 'yonetici') return {ok:false,error:'invalid_credentials'};
    try {
      const res = await this.fetcher(this.base+'/owner-recover',{
        method:'POST',credentials:'same-origin',
        headers:{'Content-Type':'application/json'},
        body:JSON.stringify({deviceId:deviceId(),client:this.client,username,code,pin}),
      });
      const data = await res.json() as Record<string,unknown>;
      if (!res.ok || data.status !== 'recovered')
        return {ok:false,error:String(data.error ?? 'unavailable')};
      this.access='';
      setFlag(false);
      return {ok:true};
    } catch { return {ok:false,error:'unavailable'}; }
  }
  activate(username: string, code: string, pin: string) {
    return this.call('activate', { username, code: code.replace(/[^A-Za-z0-9]/g, '').toUpperCase(), pin, label: label() });
  }
  unlock(pin: string) { return this.call('unlock', { pin }); }
  setPin(pin: string, currentPin?: string) { return this.call('pin', { pin, ...(currentPin ? { currentPin } : {}) }, this.access); }
  async logout() {
    await this.call('logout', {}, this.access);
    this.access = '';
    setFlag(false);
  }
}

const label = () => (/iPhone|iPad/.test(globalThis.navigator?.userAgent ?? '') ? 'iPhone' : 'Tarayıcı');
