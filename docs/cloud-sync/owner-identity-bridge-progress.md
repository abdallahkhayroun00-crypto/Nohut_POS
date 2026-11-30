# Owner identity bridge — implementation record

PR #93. These entries were moved verbatim from the branch's PROGRESS.md to preserve both sets of evidence during reconciliation with main after #92, #95, #96 and #100. The historical statements below describe the status at the time of their writing.

### Owner identity bridge (#91, 2026-11-30)

Owner-requested increment on `chatgpt/owner-identity-bridge-91`, separate from #92 provider MFA enrollment. Explicit deployment mapping of existing local owner name, ASCII cloud alias, existing provider email and UUID; no lossy global username conversion. BFF `owner-login` requires existing provider password + verified TOTP, checks provider identity and database owner/aal2/alias, then sets trusted-device PIN. Android Yönetici and cloud PWA expose device verification and PIN unlock; mapped owner aliases are reserved from staff activation/PIN-only new login. Guarded first-owner binding script requires verified existing employee ID and TOTP, refuses nonempty control plane; not executed. Staff activation retains internal provider address; real personal email not required. Synthetic BFF regressions added; CI and independent review pending. No live account/configuration or QR changes, no business data uploaded. Remaining: review full auth/security contract (including centralized rate limiting and existing staff PIN-derived credentials), verify actual local ID and approved alias, configure trusted mappings, merge/test #92 and this increment, then perform physical enrollment/first sync. #91 remains open.


- ChatGPT #93 independent follow-up: Android and both PWAs now discard active/remembered sessions when the existing authentication API explicitly returns `inactive`; add Turkish error message and synthetic regressions. This does not implement the separate Windows-to-cloud account disable operation, nor change backend authority, deployment or production data. #94 CI remains undisturbed.

## Reconciliation checkpoint

- Exact head ec745289: all six CI workflows succeeded, including Android Personel and Yönetici, PWA, PostgreSQL, auth and HTTP.
- Main f9c6217: first-sync recovery and continuous synchronization already merged. No overlapping code changes; only PROGRESS.md overlaps.
- Production deployment, physical multi-device acceptance, Windows cloud invite issuance and account lifecycle synchronization remain separate gates.
