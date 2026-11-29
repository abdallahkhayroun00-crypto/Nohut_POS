# Nohut POS V2.0 — Owner Cloud Bootstrap & 6-Char Activation Guide

Zero secrets are stored in this document or in client binaries.

## 1. Initial Owner Cloud Bootstrap (One-Time, Existing Supabase Project)
1. In **Supabase Dashboard → Authentication → Users**, create the single **Owner** email/password account and enroll **TOTP MFA** (`aal2`).
2. Bind the Owner UUID in `nohut_private.app_users` (`is_owner = true`, `role_template = 'Yönetici'`, `pos_employee_id = 1`).
3. In the SQL Editor (trusted channel) run `supabase/provisioning/issue_setup_bundle.sql`; it prints a single-use **setup bundle** (restaurant, authority epoch, bootstrap ticket). Never put `service_role` in any client app.
4. On the restaurant Windows PC open **Ayarlar › Bulut & Senkronizasyon › Bulut kurulumu**, paste the bundle and enter the Owner e-mail, password and 6-digit TOTP **once**. The PC registers itself and stores only a scoped agent token in current-user **DPAPI** (`%APPDATA%\NohutFalafel\cloud-agent.dpapi`); the password, code and owner session are not kept.
5. From then on **İlk Senkronizasyonu Başlat** is one click with no further prompt: encrypted backup (verified) → snapshot → upload → verify → activate → reconciliation (Mutabakat).
6. Production requirement: the Supabase project must allow e-mail sign-up **without** e-mail confirmation for `*@users.nohut.invalid` accounts (activation creates the provider account); such an account has no access until the owner-issued 6-character code is accepted.

## 2. Employee & Manager Cloud Activation (`İlk Aktivasyon`, 6-Char Mixed Code)
- **Format:** Exact **6 mixed alphanumeric characters** (letters + digits, no hyphen or spaces, e.g. `K7M2P9`, unambiguous alphabet excluding `0/O/1/I/L`).
- **Storage & Security:** Generated with CSPRNG, shown once to the Owner, stored only as a salted verifier (PBKDF2 locally / bcrypt in Supabase), single-use, 72h expiry, 5-attempt lockout, and 15-minute server-side throttling.
- **Stable Employee Identity:** Select the existing employee in **Windows › Kullanıcılar & Yetkiler** so the cloud account binds to their existing `pos_employee_id` (preserving historical Mesai, Vardiya, Maaş, payments, and performance).
- **Personel & Yönetici Parity:** Both Personel and Yönetici (Android & PWA) use the same 6-char `İlk Aktivasyon` flow (employee sets their own password + 5-digit trusted-device PIN). There is **no separate Finans activation code** — Finans access is governed by the authenticated session and explicit `finance.*` grants.
- **Local vs Cloud:** Local Windows 4-digit opening PIN and LAN offline sessions remain independent and keep working when internet is down.

## 3. Post-Setup Secret Rotation (Mandatory)
After production migrations and Edge Functions are verified:
1. Open **Supabase Dashboard → Account → Access Tokens**, generate a **scoped** token (minimum permissions for the Nohut project), update `SUPABASE_ACCESS_TOKEN` in GitHub Repository Secrets, and **revoke** the temporary broad token.
