// REVIEW ONLY (#111): isolated server-side owner enrollment orchestration.
// Not connected to a Pages Function route. A successful call returns a genuine
// provider session at AAL1, not an assertion of MFA. The caller must not expose
// this until the separately reviewed authorization/cutover gates are met.
import { ownerPinCandidate } from './owner-pin-candidate';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const PIN = /^[0-9]{5}$/;

export interface OwnerPinIdentity {
  ownerId: string;
  username: string;
  localUsername?: string;
  email: string;
  pepperHex: string;
}

export interface ProviderOwnerSession {
  accessToken: string;
  refreshToken: string;
  expiresIn: number;
  userId: string;
  sessionId: string;
  aal: 'aal1';
}

export interface OwnerPinProfile {
  status: string;
  username: string;
  is_owner: boolean;
  has_pin: boolean;
  mfa: boolean;
  permission_version?: number;
  grants?: string[];
  role?: string;
  employee_id?: number;
}

export interface OwnerPinBrokerPorts {
  begin(ownerId: string, deviceId: string, candidate: string): Promise<string | null>;
  issueExistingOwnerSession(ownerId: string, email: string): Promise<ProviderOwnerSession>;
  finish(ticketId: string, ownerId: string, deviceId: string, sessionId: string, pin: string): Promise<string>;
  whoami(accessToken: string, deviceId: string): Promise<OwnerPinProfile>;
  revokeSession(accessToken: string, deviceId: string): Promise<void>;
}

export type OwnerPinBrokerResult =
  | { ok: false; error: 'invalid_credentials' | 'unavailable' }
  | { ok: true; session: ProviderOwnerSession; profile: OwnerPinProfile };

export class OwnerPinBroker {
  constructor(private readonly identity: OwnerPinIdentity, private readonly ports: OwnerPinBrokerPorts) {}

  async enroll(input: { username: string; pin: string; deviceId: string; client: string }): Promise<OwnerPinBrokerResult> {
    const refused = { ok: false, error: 'invalid_credentials' } as const;
    const unavailable = { ok: false, error: 'unavailable' } as const;
    const norm = (s: string) => s.trim().normalize('NFC').toLowerCase();
    const id = this.identity;
    if (!UUID.test(id.ownerId) || !id.username || !id.email.includes('@')) return unavailable;
    if (input.client !== 'yonetici' || !UUID.test(input.deviceId) ||
        !PIN.test(input.pin) || ![id.username, id.localUsername].some(
          name => !!name && norm(name) === norm(input.username))) return refused;
    let issued: ProviderOwnerSession | undefined;
    let completed = false;
    try {
      const candidate = await ownerPinCandidate(id.ownerId, input.pin, id.pepperHex);
      const ticket = await this.ports.begin(id.ownerId, input.deviceId, candidate);
      if (ticket === null) return refused;
      if (!UUID.test(ticket)) return unavailable;
      // Issue a session only after the committed account-wide PIN check.
      issued = await this.ports.issueExistingOwnerSession(id.ownerId, id.email);
      if (issued.userId !== id.ownerId || !UUID.test(issued.sessionId) ||
          issued.aal !== 'aal1' || !issued.accessToken || !issued.refreshToken ||
          !Number.isFinite(issued.expiresIn) || issued.expiresIn <= 0) return unavailable;
      const verdict = await this.ports.finish(ticket, id.ownerId, input.deviceId, issued.sessionId, input.pin);
      if (verdict !== 'enrolled') return refused;
      const who = await this.ports.whoami(issued.accessToken, input.deviceId);
      if (who.status !== 'ok' || who.username !== id.username ||
          who.is_owner !== true || who.has_pin !== true || who.mfa !== false) return unavailable;
      completed = true;
      return { ok: true, session: issued, profile: who };
    } catch {
      return unavailable;
    } finally {
      if (issued?.accessToken && !completed) {
        // Never release credentials for a failed enrollment. Revoke this
        // session only, not the owner's other working devices.
        try { await this.ports.revokeSession(issued.accessToken, input.deviceId); } catch { /* fail closed */ }
      }
    }
  }
}
