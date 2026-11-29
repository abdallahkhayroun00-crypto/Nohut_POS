# Nohut POS V2.0 — Supabase Production Migration & Edge Deploy Runbook

This runbook governs manual deployment to the **existing** Nohut Supabase project
(do **not** create a new Supabase project).

Current verified baseline (2026-11-29):
- Existing Supabase project is active with **0 recorded production migrations**.
- `qr-publisher-check` V4 is already deployed on the existing project.
- Repository contains **76 verified SQL migrations** under `supabase/migrations/`.

---

## 1. Required GitHub Actions Secrets

Configure in **GitHub Repository → Settings → Secrets and variables → Actions**:

| Secret | Status | Purpose |
| --- | --- | --- |
| `SUPABASE_PROJECT_REF` | Already configured | Target existing Supabase project ref |
| `SUPABASE_URL` | Already configured | Read-only Edge Function verification URL |
| `SUPABASE_PUBLISHABLE_KEY` | Already configured | Publishable `apikey` header for read-only verification |
| `SUPABASE_ACCESS_TOKEN` | **Add once** | Supabase Personal Access Token (`sbp_...`) for CLI link, `db push`, and Edge deploy |
| `SUPABASE_DB_PASSWORD` | **Add once** | Existing Supabase Postgres database password for `supabase link` / `supabase db push` |
| `NOHUT_VERIFY_AGENT_TOKEN` | Optional | Enrolled agent token for automated read-only Edge checks (if omitted, verify steps skip cleanly) |

All sensitive values are masked with `::add-mask::` and never printed in workflow logs.

---

## 2. Pre-Migration Backup (Mandatory Before `apply_migrations`)

Before applying production migrations:
1. Open **Supabase Dashboard → Database → Backups** and verify the latest daily backup / Point-in-Time Recovery (PITR) checkpoint is healthy.
2. *(Recommended extra local safety copy)* From a trusted machine, capture a pre-migration dump:
   ```bash
   pg_dump --format=custom --no-owner --no-privileges \
     --file="nohut_supabase_pre_v2_$(date -u +%Y%m%dT%H%M%SZ).dump" \
     "postgresql://postgres:<DB_PASSWORD>@db.<PROJECT_REF>.supabase.co:5432/postgres?sslmode=require"
   ```

---

## 3. Step-by-Step Deployment via GitHub Actions

Workflow: **Actions → Nohut Supabase Production Migrations & Edge Deploy (Manual)**
(`.github/workflows/nohut-supabase-production-deploy.yml`)

### Step A — Preflight & Dry-Run (Read-Only, Zero DB Changes)
1. Click **Run workflow** on branch `main`.
2. Select:
   - `mode`: `preflight_dry_run`
   - `confirm_production_apply`: *(leave blank)*
   - `deploy_edge_functions`: `false`
3. Inspect the workflow **Summary**:
   - Confirm `Local migrations validated: 76` (zero duplicate timestamps).
   - Confirm `Current Remote Migration History` matches expected baseline.
   - Review `supabase db push --dry-run` output cleanly.

### Step B — Explicit Production Migration Apply + Edge Deploy
> **Tip:** Merge PRs `#60`, `#52` (Trendyol Cloud Proxy), and `#53` (Cloud QR Publisher) to `main` first if you want all 4 Edge Functions deployed in the same run.

1. Click **Run workflow** on branch `main`.
2. Select:
   - `mode`: `apply_migrations`
   - `confirm_production_apply`: `APPLY_PRODUCTION_MIGRATIONS` *(must match exactly)*
   - `deploy_edge_functions`: `true`
   - `verify_cloud_capabilities`: `true`
   - `verify_trendyol_proxy`: `false` *(or `true` once `NOHUT_VERIFY_AGENT_TOKEN` is set)*
   - `verify_qr_publisher_check`: `true`
3. Confirm the job summary shows:
   - `Verified applied migrations: 76/76`
   - `Restaurant data uploaded: none (0 rows)`
   - `Feature flags modified: none (disabled-by-default preserved)`

---

## 4. Rollback Instructions

- **NEVER** run `supabase db reset` against production.
- **If `db push` fails mid-migration:** Postgres executes each migration inside its own transaction (`begin; ... commit;`), so the failing migration rolls back automatically without partial DDL. Inspect the exact error, fix the migration on a new branch, and re-run `preflight_dry_run`.
- **If a full rollback to the pre-migration state is required:**
  1. Restore the pre-migration backup or PITR timestamp in **Supabase Dashboard → Database → Backups**.
  2. Re-verify `supabase migration list --linked` returns to the pre-migration state.
  3. Existing `qr-publisher-check` V4 Edge Function remains independent of database rollbacks.

---

## 5. Safety Guarantees
- Zero automatic upload of restaurant POS data (First Sync stays strictly owner-initiated from Windows POS).
- Feature flags `NOHUT_TRENDYOL_PROXY_ENABLED` and `NOHUT_QR_PUBLISHER_ENABLED` are never enabled by this workflow.
- Local QR publisher and Windows DPAPI fallbacks remain untouched.
