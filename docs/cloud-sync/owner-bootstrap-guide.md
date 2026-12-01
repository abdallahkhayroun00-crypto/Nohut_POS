# Nohut POS V2.0 — Owner Cloud Bootstrap & 6-Char Activation Guide

Zero secrets are stored in this document or in client binaries.

## 1. Initial Owner Cloud Bootstrap (One-Time, Existing Supabase Project)
1. In **Supabase Dashboard → Authentication → Users**, create the single **Owner** email/password account and enroll **TOTP MFA** (`aal2`).
2. After verifying the actual existing local employee ID (never assume `1`), complete the guarded `supabase/provisioning/bind_initial_owner.sql` in the trusted SQL Editor. Use the existing provider UUID, the approved unique ASCII cloud alias, and the verified existing employee ID. It refuses an initialized control plane and requires verified provider TOTP. Do not create another owner. Do not run this before code review and physical identity verification.
3. In the SQL Editor (trusted channel) run `supabase/provisioning/issue_setup_bundle.sql`; it prints a single-use **setup bundle** (restaurant, authority epoch, bootstrap ticket). Never put `service_role` in any client app.
4. On the restaurant Windows PC open **Ayarlar › Bulut & Senkronizasyon › Bulut kurulumu**, paste the bundle and enter the Owner e-mail, password and 6-digit TOTP **once**. The PC registers itself and stores only a scoped agent token in current-user **DPAPI** (`%APPDATA%\NohutFalafel\cloud-agent.dpapi`); the password, code and owner session are not kept.
5. From then on **İlk Senkronizasyonu Başlat** is one click with no further prompt: encrypted backup (verified) → snapshot → upload → verify → activate → reconciliation (Mutabakat).
6. Production requirement: the Supabase project must allow e-mail sign-up **without** e-mail confirmation for `*@users.nohut.invalid` accounts (activation creates the provider account); such an account has no access until the owner-issued 6-character code is accepted.

### Existing owner identity and trusted mobile devices (Issue #91)
- Keep the local username unchanged. The database cloud alias must match `^[a-z0-9][a-z0-9._-]{2,31}# Nohut POS V2.0 — Owner Cloud Bootstrap & 6-Char Activation Guide

Zero secrets are stored in this document or in client binaries.

## 1. Initial Owner Cloud Bootstrap (One-Time, Existing Supabase Project)
1. In **Supabase Dashboard → Authentication → Users**, create the single **Owner** email/password account and enroll **TOTP MFA** (`aal2`).
2. After verifying the actual existing local employee ID (never assume `1`), complete the guarded `supabase/provisioning/bind_initial_owner.sql` in the trusted SQL Editor. Use the existing provider UUID, the approved unique ASCII cloud alias, and the verified existing employee ID. It refuses an initialized control plane and requires verified provider TOTP. Do not create another owner. Do not run this before code review and physical identity verification.
3. In the SQL Editor (trusted channel) run `supabase/provisioning/issue_setup_bundle.sql`; it prints a single-use **setup bundle** (restaurant, authority epoch, bootstrap ticket). Never put `service_role` in any client app.
4. On the restaurant Windows PC open **Ayarlar › Bulut & Senkronizasyon › Bulut kurulumu**, paste the bundle and enter the Owner e-mail, password and 6-digit TOTP **once**. The PC registers itself and stores only a scoped agent token in current-user **DPAPI** (`%APPDATA%\NohutFalafel\cloud-agent.dpapi`); the password, code and owner session are not kept.
5. From then on **İlk Senkronizasyonu Başlat** is one click with no further prompt: encrypted backup (verified) → snapshot → upload → verify → activate → reconciliation (Mutabakat).
6. Production requirement: the Supabase project must allow e-mail sign-up **without** e-mail confirmation for `*@users.nohut.invalid` accounts (activation creates the provider account); such an account has no access until the owner-issued 6-character code is accepted.

. An explicit operator-approved mapping is required; do not globally transliterate Turkish usernames (collision risk).
- Configure the same server-side Cloudflare Pages bindings for both apps: `NOHUT_OWNER_USERNAME` (the stored cloud alias), `NOHUT_OWNER_LOCAL_USERNAME` (exact existing local name), `NOHUT_OWNER_EMAIL` (existing provider email), `NOHUT_OWNER_USER_ID` (existing provider UUID). Verify they refer to the same bound owner. No password, TOTP seed, PIN or elevated database key goes in environment settings or code. Keep owner configuration out of public client bundles.
- Windows one-time authorization continues to use the existing provider email/password + TOTP and the single-use ticket. Mobile Yönetici **Sahip Doğrulama** (Android **Yeni sahip cihazını doğrula**) accepts the configured local name or cloud alias, the same strong cloud password, provider TOTP, and a new 5-digit trusted-device PIN. It does not create a provider account. Subsequent trusted unlock uses only the PIN; lost/revoked/locked sessions require new-device verification again. PIN change for the mapped owner goes through that verification, never changes the provider password.
- Employee personal e-mail is not mandatory. Existing activation uses an internal provider address; preserve employee IDs and local names/PINs/history. A personal email, if collected with consent for verified recovery later, is separate and optional; no email collection or recovery change in this PR. Never use an unverified contact email as an identity key.
- Release gates: confirm provider MFA behavior and recent password AMR, actual configured binding and deployment, server-side security review, tests on all clients, and first sync acceptance. No live settings or accounts changed by this source change.

## 2. Employee & Manager Cloud Activation (`İlk Aktivasyon`, 6-Char Mixed Code)
- **Format:** Exact **6 mixed alphanumeric characters** (letters + digits, no hyphen or spaces, e.g. `K7M2P9`, unambiguous alphabet excluding `0/O/1/I/L`).
- **Storage & Security:** Generated with CSPRNG, shown once to the Owner, stored only as a salted verifier (PBKDF2 locally / bcrypt in Supabase), single-use, 72h expiry, 5-attempt lockout, and 15-minute server-side throttling.
- **Stable Employee Identity:** Select the existing employee in **Windows › Kullanıcılar & Yetkiler** so the cloud account binds to their existing `pos_employee_id` (preserving historical Mesai, Vardiya, Maaş, payments, and performance).
- **Personel & Yönetici Parity:** Both Personel and Yönetici (Android & PWA) use the same 6-char `İlk Aktivasyon` flow (employee sets their own password + 5-digit trusted-device PIN). There is **no separate Finans activation code** — Finans access is governed by the authenticated session and explicit `finance.*` grants.
- **Local vs Cloud:** Local Windows 4-digit opening PIN and LAN offline sessions remain independent and keep working when internet is down.

## 3. Post-Setup Secret Rotation (Mandatory)
After production migrations and Edge Functions are verified:
1. Open **Supabase Dashboard → Account → Access Tokens**, generate a **scoped** token (minimum permissions for the Nohut project), update `SUPABASE_ACCESS_TOKEN` in GitHub Repository Secrets, and **revoke** the temporary broad token.
