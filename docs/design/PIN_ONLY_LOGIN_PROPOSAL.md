# Proposal: PIN-only daily login for Personel and Yönetici (NOT IMPLEMENTED)

Status: proposal only. Nothing in this document is built. It needs the owner's
explicit yes before any code is written (owner request 2026-11-29: "PIN only,
no mandatory first-run QR pairing"). The Windows 4-digit opening PIN (#55) is
unchanged by this proposal.

## What the owner asked for

1. Staff and owner open Personel / Yönetici with a PIN only, every day.
2. No mandatory first-run QR pairing in cloud mode.
3. Credentials that belong to one device.

## Proposed design

**First run on a phone (once per device).** The person signs in with their
username and password, or with the 6-character activation invite the owner
created. The server then registers the device: the app generates a random
256-bit device secret inside Android Keystore (iOS/PWA: the platform's
non-exportable key store where available, otherwise secure storage) and sends
only its hash. The server stores `(account, device id, secret hash,
created, last used, revoked)`.

**Every day after that.** The person types only their PIN. The app sends
`device id + proof of the device secret + PIN` over TLS. The server accepts it
only when all three match the same account. The PIN alone is never enough, and
the device secret alone is never enough.

**QR pairing becomes optional.** In cloud mode no QR is needed. The restaurant
LAN pairing stays available as a faster local path and as a fallback when the
internet is down, but it is no longer a first-run requirement.

## Security properties and limits

| Topic | Decision |
|---|---|
| PIN length | 5 digits minimum (same as today), no trivial sequences |
| Guessing | Server-side throttle per account and per device: 5 wrong PINs lock that device for 1 minute, doubling to 30 minutes; 10 wrong PINs in a day require the password again. Counters are persisted server-side, not in the app |
| Stolen phone | The owner (or a manager with the permission) revokes the device in Cihazlar; the next request fails and the session ends. A thief also needs the PIN, and cannot export the device secret from Keystore |
| Shared phone | One device registration belongs to one account. A second person signs in with their own password first, which registers a separate device record |
| Owner account | Yönetici keeps the extra step for money-moving actions: password re-entry (or the existing MFA when enabled) is still required for payroll payment, refunds and permission changes. PIN-only covers reading and ordinary operations |
| Windows-only areas | Bulut & Senkronizasyon and Yedekleme stay Windows-only and are not reachable by PIN |
| Password reset | Password and PIN reset remain owner-controlled; resetting a password revokes that person's devices |
| Identity | The acting employee always comes from the authenticated server session, never from a picker |
| Audit | Device registration, PIN failures, lockouts and revocations are written to the audit log |

## Honest trade-offs

- A 5-digit PIN has only 100,000 combinations. It is safe here only because of
  the device secret plus the server-side lockout; without those it would not be.
- Removing the QR step means a new phone needs the owner to issue an invite or
  the person's password. That is the intended replacement for pairing.
- If Android Keystore is unavailable (rooted or very old devices) the app should
  refuse PIN-only mode and keep asking for the password.

## Work needed if approved

1. Migration: `device_credentials` table, register / verify / revoke RPCs with
   persisted throttle (staging first; no production apply without the usual gate).
2. Login BFF: `/api/auth/device/register`, `/api/auth/device/pin`.
3. Android: Keystore secret, PIN screen as the daily entry, password only on
   first run and after revocation; PWAs the same with WebCrypto/non-extractable keys.
4. Windows Ayarlar › Güvenlik: device list with revoke.
5. Tests: throttle persistence, revoked device, wrong account/device mix-up,
   concurrent attempts, Keystore-unavailable fallback.

## Decision needed from the owner

Reply "yes, PIN-only as proposed" (or list the changes you want) on the PR or
in the project chat. Until then nothing is built.
