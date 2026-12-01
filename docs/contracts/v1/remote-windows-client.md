# Remote Windows client — owner decision 2026-11-30

Status: launch isolation, login UI, native Supabase owner adapter, read-only dashboard and gated command adapter implemented; synthetic CI and production/physical acceptance pending.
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
`remote_windows_auth.dart` defines the injected authentication boundary. `remote_windows_app.dart` implements identifier/PIN, server-requested owner password + TOTP or trusted-device approval, generic refusal, and logout. It clears sensitive text controllers after each submission. The production entry supplies the candidate adapter only with the explicit NOHUT_REMOTE_WINDOWS_OWNER build flag, off by default; no real account in synthetic test builds. Synthetic widget tests cover refusal, trusted unlock, conditional MFA, approval, logout and no cashier mount; CI is required before claiming they pass. Existing mobile BFF's PIN-derived password new-device registration is not an acceptable substitute for remote device approval.

## Native owner candidate (2026-11-30)
- Existing deployed public RPC signatures were read from PostgreSQL: register_device, whoami, verify_pin, set_pin, logout, owner_overview, enqueue_command and command_status. The candidate uses direct HTTPS to the configured Supabase project and its publishable key, no Cloudflare Pages or LAN requirement. No live RPC mutations were performed.
- First device: identifier + chosen five-digit PIN, then existing provider password and verified TOTP (email entered if alias alone). The provider authenticates, and database whoami must return owner, MFA, matching username and trusted PIN before enabling the dashboard. Daily reopen rotates the DPAPI-protected refresh token, checks registered session and server PIN, and only then exposes access internally. Logout revokes the current application session and uses provider scope=local, never global logout.
- Compatibility decision: use the existing `yonetici` **remote permission surface**, not a privileged Windows installation. Device label is Uzak Bilgisayar (Windows). This is not a distinct server client class; further design/review is required if a separate Windows remote policy is needed. No agent token, primary database or local provider credentials are accessed. The original distinct-client proposal remains a future security gate.
- Important limitation: current provider refresh-token/session design does not itself enforce a server-side PIN gate against code running as the same Windows user; DPAPI is OS-user protection, not a new independent auth factor. Before production rollout, review server-side trusted-device enrollment, stronger device-bound proof and PIN/session enforcement. Staff device approval is not implemented. Do not enable owner candidate on production or claim physical verification.
- Dashboard reads owner_overview using current session. It warns that primary online status and projection freshness are unverified. No stored financial data, no synthetic values shown as live. Command adapter accepts stable request UUID, only platform actions, and uses current permission version. Default allowCommands=false; no UI invokes writes. Require authority heartbeat and durable pending receipt/lost ACK tests before enabling. Full feature parity is not implemented.
- Auth adapter tests use in-memory vault and synthetic transport; Windows DPAPI and actual provider behavior still need physical test. NOHUT_REMOTE_WINDOWS_OWNER defaults false.
