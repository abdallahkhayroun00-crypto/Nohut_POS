# Remote Windows client — owner decision 2026-11-30

Status: launch isolation and conditional login UI implemented; production auth adapter, data and commands not enabled.
Related #28 #93 #94 #96. Windows 1 remains sole offline-first transaction authority.

## Scope
- Same installed Windows application, explicit Uzak Bilgisayar entry, internet from another country. No LAN dependency, VPN requirement, port forwarding, agent token, local cashier creation or initial sync.
- Giriş Yap: Kullanıcı adı veya E-posta, five-digit PIN. Verified enrolled devices unlock using a device-bound session. Do not treat knowledge of a PIN as first-device proof.
- New, revoked or suspicious devices require additional proof. Owner: existing provider credential plus TOTP until independently reviewed passwordless proof is available. Employee: approved trusted-device enrollment or existing activation/reauth flow. Optional verified email may identify the account; never invent identities or expose account existence.
- Server-derived distinct remote Windows client classification (proposed `windows_remote`). Do not spoof privileged `windows` or change existing grants until reviewed. Deny sync/backup/restore/authority rotation, local integration secrets and local printer access for remote devices, including owner. Device revocation, rate limits, lockout and audit are server-enforced.
- Reuse cloud reads and command receipts; pending != completed. Primary unavailable: stale-labelled reads, commands disabled except explicitly approved pending operations. All writes executed once by primary. No local transaction master or automatic fallback to one.
- No mandatory VPN: verify endpoint reachability in Türkiye and abroad. Existing Pages reachability issue is unresolved; any hosting change or paid service needs separate approval.

## Increments and acceptance
1. Isolated launch before PosStore, LAN server, printers, platform polling and sync agent. Existing primary startup unchanged. Separate Start menu shortcut. No sign-in until real server implementation.
2. Authenticated remote-client capability and permission contract; prove denied privileged windows operations, new-device proof, trusted PIN, revocation and throttling. Reuse #93/#94 and secure OS storage, no passwords/PIN stored.
3. Shared dashboard, orders, workforce and reporting adapters; preserve existing stable IDs, server grants and freshness. Command confirmation, duplicate/lost ACK, no replay of financial/platform/printing side effects.
4. Two physical Windows machines on separate internet networks; no production authority rotation or data upload during testing. Synthetic fixtures for writes; production read-only checks with approved account. Verify primary keeps working offline.

No changes to active production data, Cloudflare, Supabase or public QR menu in this increment.

## Login UI implementation
`remote_windows_auth.dart` defines the injected authentication boundary. `remote_windows_app.dart` implements identifier/PIN, server-requested owner password + TOTP or trusted-device approval, generic refusal, and logout. It clears sensitive text controllers after each submission. The production entry deliberately supplies no adapter until authenticated server enrollment and remote authorization are implemented. Synthetic widget tests cover refusal, trusted unlock, conditional MFA, approval, logout and no cashier mount; CI is required before claiming they pass. Existing mobile BFF's PIN-derived password new-device registration is not an acceptable substitute for remote device approval.
