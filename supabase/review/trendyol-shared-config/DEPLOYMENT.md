# Shared integration rollout — disabled until reviewed

Scope: one-time owner-approved import of existing Windows DPAPI Trendyol and Google credentials. No cloud scheduler, no credential export, no new order or review operations. Keep existing local integration untouched.

## Preconditions
- All CI for the exact release commit green, including the Deno entrypoints and disposable PostgreSQL tests.
- Review the isolated integration-only ten-minute MFA session, the private runtime function and the separate login. No general POS session is created.
- Turn review SQL into tracked migrations through the established migration workflow, with backup/restore review and advisors. The review files are not automatically applied.
- Create a dedicated server-only login named nohut_integration_login, member of nohut_integration_runtime only. No superuser, bypassrls, direct table grants or broad default database permissions. Verify grants using that actual role.
- Provision through a secure secret-management channel (never Git, logs, chat, or an uploaded plaintext file): NOHUT_SHARED_CONFIG_DB_URL, NOHUT_SHARED_CONFIG_WRAPPING_KEY (32 random bytes encoded as 64 lowercase hex characters), NOHUT_SHARED_CONFIG_PUBLISHABLE_KEY. Verify TLS with the actual pooler certificate; no disabling certificate validation. Keep wrapping key protected and recoverable; no rotation or recovery implemented yet.
- Keep NOHUT_SHARED_CONFIG_ENABLED false. Deploy only new trendyol-shared-config and google-shared-config functions; keep existing functions unchanged. Require JWT verification compatible with the project signing keys; the handler additionally calls the verified owner binding RPC.
- Initially grant no public execute for the binding function. After review of the scoped session and tests, grant execute to authenticated only; the function itself verifies aal2, active owner, registered Windows device, current agent token and auth session. No anon grant.
- With disabled endpoints, verify authenticated requests return disabled and unauthenticated requests are denied. Verify no secrets appear in logs or responses.
- Enable only after a physical Windows owner import release is approved. The Windows build flag NOHUT_SHARED_INTEGRATION_IMPORT remains false until endpoint checks pass.
- Owner explicitly selects Buluta Güvenli Kaydet and signs in with MFA. No API re-entry if the local record is readable. No overwrite or deletion. Test one provider at a time and confirm existing local operation continues.
- Windows 2/3 operational access is a separate requirement; do not claim that initial import supplies it.

## Rollback
Turn off the server enable flag, leave Windows build flag off, revoke dedicated login and authenticated binding grant if required. Preserve local DPAPI records and encrypted cloud records; no automatic deletion, provider revocation, or rotation. Never use the old Windows agent enrollment flow to register multiple cashier authorities.

## Outstanding gates
Exact-head CI, real runtime role login/TLS, secure server secret provisioning, migration and deployment, physical verification, other trusted Windows access and exclusive Windows-triggered Trendyol actions. No production credentials have been moved.
