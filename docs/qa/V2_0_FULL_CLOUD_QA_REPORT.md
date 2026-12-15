# Nohut POS V2.0 Full Cloud — Independent QA & Security Release Readiness Report

- **Prepared by:** Antigravity / Gemini (Backend, Supabase, Security & Independent QA)
- **Date:** 2026-11-29
- **Target Release:** `v2.0.0` (Full Cloud — Windows-Authoritative Offline-First POS + Supabase Cloud Sync + Android Personel/Yönetici + iPhone/Cloud PWAs + LAN)
- **Active Branch Inventory:**
  - `main`: includes merged **PR #44** (`4daccb5`) and **PR #51** (`e44c639`, `c14b8ec` v2.0.0).
  - **PR #46** (`gemini/backend-continuation` → `main`, head `27c3c05`): **12/12 CI GREEN** — single authoritative backend & first-sync contract (69+2 = **71 migrations**, **35 SQL test suites** under both `postgres` and `cloud_migrator` `NOSUPERUSER NOBYPASSRLS`, `cloud-capabilities` v1, Phase 6 Sales Analytics & Performance projections, manual Edge deploy/verify workflow).
  - **PR #52** (`gemini/trendyol-cloud-proxy-v1` → PR #46, head `672951d`): **5/5 CI GREEN** — Claude independent review: **`NO BLOCKERS`**; 8/8 synthetic tests PASS (incl. concurrent `execute` race + per-agent read rate limit).
  - **PR #53** (`gemini/cloud-qr-publisher-v2` → PR #46, head `00b415d`): **4/4 CI GREEN** — Claude independent review: **`NO BLOCKERS`** on core JS + SQL part 1; 13/13 suites (123 checks) PASS; `makeAssetTreePlanner` wired into `compose-publisher.mjs` & `runtime.mjs`; SQL part 2 (`image-staging.review.sql`) pending final review.
  - **PR #55** (`claude/project-thread-51u0i4` → `main`, head `405c3b2`): **2/2 CI GREEN** — Independent Security QA Pass 23: **`NO BLOCKERS`** (4-digit Windows opening PIN, PBKDF2-HMAC-SHA256 120k iterations, zero hardcoded PIN).
  - **PR #45** (`gemini/independent-qa` → `main`): Independent QA audit ledger (`GEMINI_PROGRESS.md` + this report).

---

## 1. Automated Verification Matrix (Measured Evidence)

| Domain / Suite | Target | Result | Status |
|---|---|---|---|
| **PostgreSQL 16 Migrations & RLS (`postgres` superuser)** | PR #46 (`27c3c05`) | **71/71 migrations, 35/35 SQL tests PASS** | Verified |
| **PostgreSQL 16 Migrations & RLS (`cloud_migrator`, `NOSUPERUSER NOBYPASSRLS`)** | PR #46 (`27c3c05`) | **71/71 migrations, 35/35 SQL tests PASS** | Verified |
| **HTTP-to-Postgres 16 E2E Integration** | PR #46 (`27c3c05`) | **2/2 PASS** (`synthetic-http-postgres` CI GREEN) | Verified |
| **Cloud Capabilities v1 Edge Function** | PR #46 (`27c3c05`) | **7/7 PASS** (`synthetic-cloud-capabilities` CI GREEN) | Verified |
| **Trendyol Cloud Proxy v1 Edge Function** | PR #52 (`672951d`) | **8/8 PASS** (`synthetic-trendyol-proxy` CI GREEN; Claude `NO BLOCKERS`) | Verified |
| **Cloud QR Publisher v2 Edge Function + Check** | PR #53 (`00b415d`) | **13/13 suites (123 checks) + 8/8 check PASS** (Claude `NO BLOCKERS` on core JS & SQL part 1) | Verified (SQL part 2 pending) |
| **Windows POS Desktop Suites** | PR #46 (`27c3c05`) & PR #55 (`405c3b2`) | `windows-app` **PASS**, `windows_pin_lock_test` **5/5 PASS**, `cloud_capabilities`/`initial_sync`/`platform`/`workforce` **29/29 PASS** | Verified |
| **Android Native (`flutter_personel` — Personel & Yönetici)** | PR #46 (`27c3c05`) | **143/143 PASS** + `android-apk` **4/4 PASS** + `emulator` **PASS** | Verified |
| **PWAs (Personel + Yönetici + Login BFF)** | PR #46 (`27c3c05`) | **43/43 PASS** (`shared` 28 + `bff` 7 + `cloud-commands` 8) + `build` **PASS** | Verified |
| **Configuration & Signing Verification** | `chatgpt/verify-nohut-configuration` (`45914145606`) | Cloudflare + Android Signing + Supabase: **3/3 `success`** | Verified |
| **Independent QA Passes 1–23** | PR #44, #51, #55 | **QA-01 through QA-30 ALL VERIFIED RESOLVED**; Pass 23 (`405c3b2`) **PASS** | Verified |

---

## 2. Security & Role-Boundary Audit Summary

1. **Zero Per-PC Secrets Architecture:**
   - GitHub App PEM (`NOHUT_QR_GITHUB_PRIVATE_KEY`), Trendyol GO credentials (`NOHUT_TRENDYOL_*`), and future Yemeksepeti/Migros/Uber Eats keys live exclusively in Supabase Edge Function Secrets.
   - `GET`/`POST /functions/v1/cloud-capabilities` returns strictly tenant-scoped booleans (`version: 1`, `qrPublish`, `providers.{trendyol_go,yemeksepeti,migros_yemek,uber_eats}`), failing closed until both explicit `NOHUT_*_ENABLED=true` and valid secrets are present.
   - Windows client (`cloud_capabilities.dart`, verified Pass 21) fails closed to `CloudCapabilities.none` and preserves local DPAPI paths until verified cutover.
2. **Windows Opening PIN (PR #55 `405c3b2` — Pass 23 PASS):**
   - Zero hardcoded/default PIN in repo or `Setup.exe`.
   - Salted PBKDF2-HMAC-SHA256 (`120,000` iterations, 16-byte `Random.secure()` salt, constant-time compare).
   - Persistent exponential throttle (5 wrong tries → 1 min lock, doubling to 30 min); raw SQL write avoids leaking verifier into `auth_audit`.
3. **Role & Tenant Isolation (SQL Suite 35/35 PASS):**
   - `FORCE RLS` + zero direct table grants to `public`/`anon`/`authenticated`/`service_role` on all `nohut_private` tables.
   - `sync.*` and `backup.*` strictly Windows-only (`windows_only` refusal for all remote clients including owner).
   - `nohut_personal_performance_view` & `nohut_workforce_own_week` derive `pos_employee_id` strictly from `auth.uid()`; cross-employee and cross-tenant reads verified denied/empty.
   - `nohut_daily_report_view` strictly forbids `staffHours`/`workingHours`.
   - `nohut_private.contains_forbidden_secret_key` rejects credential fields in all synced payloads.

---

## 3. Scale, Financial Integrity & Disconnect-Recovery Stress Test (`QA-31` & `QA-31B`)

### Critical Production Bottleneck Caught & Fixed Before Release
- **`QA-31` (Single-Call Activation Timeout at 10,000 Orders):** Initial 10,000-order / 50,000-item stress run uploaded all 101 batches in **47.61s** (0 live leaks at 50% disconnect, 5/5 duplicate replays clean), but single-call `nohut_agent_activate_initial_sync` exceeded 120s.
  - **Fix (`b6d641b`, `20261129020000_nohut_initial_sync_chunked_promotion.sql`):** Added backward-compatible `public.nohut_agent_promote_initial_sync_chunk(p_token, p_migration_id, p_expected_batches, p_expected_manifest_sha256, p_max_batches)` so large snapshots promote in bounded chunks while keeping `activate_initial_sync` $O(1)$ (**0.19s**).
- **`QA-31B` ($O(N^2)$ Full-Table Scan in `apply_typed_projection`):** Live `pg_stat_user_tables` profiling caught `where to_jsonb(t) @> $1` scanning **6,568,500 sequential tuples** on just **3,625 rows** (48.8s for a single 125-order chunk at 600 orders).
  - **Fix (`cb968db`, `20261129021000_nohut_typed_apply_pk_index_fix.sql`):** Replaced `to_jsonb(t) @> $1` with exact composite primary-key B-tree index lookup ($O(\log N)$), eliminating the quadratic degradation for both initial sync and live restaurant writes.

- **`QA-31C` (`b6e5f0b`, `20261129022000_nohut_chunked_promotion_abort_safety.sql`):** Hardened `nohut_agent_abort_initial_sync` so aborting mid-chunked-promotion atomically calls `clear_restaurant_projections` (verified in `initial_sync_chunked_promotion_test.sql`: **0 partial rows remain**), and allowlisted `nohut_agent_promote_initial_sync_chunk` in `flutter_desktop/lib/supabase_agent_transport.dart`.

### Measured Post-Fix FULL 10,000-Order / 50,000-Item Stress & Financial Reconciliation Results (`b6e5f0b`, 74 Migrations)
- **Dataset:** **10 employees**, **12 distinct months**, **10,200 orders** (10,000 initial + 200 live incremental), **51,000 order items** (50,000 + 1,000), **12,240 payments** (40% Nakit, 40% Kart, 20% Karma split).
- **Disconnect & Idempotency:**
  - Mid-upload 50% disconnect live leak: **`0` rows** (zero partial snapshot leak).
  - Duplicate batch replays after reconnect: **`5/5` returned `duplicate`**.
  - Lost-ACK incremental transaction replays: **`50/50` returned `duplicate`**.
- **Measured Timings (Docker PostgreSQL 16):**
  - Upload (201 batches + 5 duplicate replays): **`71.96s`**
  - Chunked promotion (41 bounded chunks): **`222.75s` total**, **max single chunk `6.34s`** (flat $O(\log N)$ from order #1 to #10,000 — **10× below Supabase's 60s HTTP timeout**)
  - Final `activate_initial_sync`: **`0.75s`**
  - Live incremental ingest (200 orders + 50 duplicate replays): **`55.52s`**
- **Penny-for-Penny (`Kuruş`) Financial Reconciliation (Windows Source vs Supabase Postgres):**
  - `orders`: **`10,200` / `10,200`** (0 lost, 0 duplicated)
  - `order_items`: **`51,000` / `51,000`** (0 lost, 0 duplicated)
  - `payments`: **`12,240` / `12,240`** (0 lost, 0 duplicated)
  - `orders.total_kurus` = `orders.paid_kurus` = `payments.amount_kurus` = **`864,450,000` kuruş (`8,644,500.00 ₺`)**
  - `nakit_kurus` (`432,225,000`) + `kart_kurus` (`432,225,000`) = **`864,450,000`**
  - **Financial Discrepancy:** **`0` kuruş**
- **Full 2-Role Postgres 16 Verification:** **74/74 migrations & 36/36 SQL tests PASS** under both `postgres` superuser and `cloud_migrator` (`NOSUPERUSER NOBYPASSRLS`).

---

## 4. Remaining Gates Before Official `v2.0.0` Tag

### Engineering / Review Gates (Agents)
1. **Claude independent review & merge of PR #46 (`27c3c05`) → `main`** (and PR #55 `405c3b2` → `main`).
2. **Retarget & merge PR #52 (`672951d`) & PR #53 (`00b415d`, after SQL part 2 `image-staging.review.sql` review) → `main`.**
3. **Client wiring on `main`:** One-click `İlk Senkronizasyon` on Windows using DPAPI agent token against PR #46 RPCs + PWA/Android cloud data & login wiring against synthetic Supabase.

### Owner-Only Physical & Production Gates (Never Bypassed by Agents)
1. **KVKK legal sign-off** before any real personal data upload or production staff account creation.
2. **Manual run of `.github/workflows/nohut-supabase-edge-deploy-verify.yml`** (`verify_only` / `deploy_and_verify`) to verify existing Supabase Secrets read-only (`cloud-capabilities`, `trendyol-proxy verify`, `qr-publisher-check`) with zero live mutations or public QR writes.
3. **Explicit Owner Cutover Approval** before enabling `NOHUT_TRENDYOL_PROXY_ENABLED=true`, `NOHUT_QR_PUBLISHER_ENABLED=true`, or deploying Cloudflare PWA auth functions.
4. **Physical Acceptance Checklist:**
   - Windows Defender-on clean install & upgrade of `Setup.exe` (existing data preserved, 4-digit PIN gate, `PIN Değiştir`).
   - Second-PC encrypted backup restore verification.
   - Physical XP-237B thermal printer & InPOS card terminal test.
   - Signed Android Personel & Yönetici APKs on physical Android device.
   - Physical iPhone Safari over trusted local HTTPS LAN (`/personel` & `/yonetici`) and remote PWA.
