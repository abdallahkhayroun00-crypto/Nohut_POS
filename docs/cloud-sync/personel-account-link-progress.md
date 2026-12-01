# Existing Personel account linking — implementation record

PR #94. Historical progress entries moved from the shared PROGRESS.md to preserve the full synchronization history already merged to main.

### Existing Personel cloud linking (#91, 2026-11-30)

Owner requested starting the remaining local-account linkage. ChatGPT claim on `chatgpt/personel-cloud-link-91`: Windows read-only per-account preflight with explicit cloud username, existing employee ID, unchanged local role and exact explicit grants. Refuses missing/ambiguous employee linkage, inactive/owner accounts, local alias collisions, unknown/owner-only permissions; does not export PIN verifiers, device tokens, personal email or session records. Tests added for these cases. The payload targets the existing `nohut_issue_cloud_activation_invite` RPC; no remote call or local credential reset yet. Remaining: Claude/Gemini wire owner-aal2 issuance to the verified Windows restaurant binding (do not reuse local issueActivation which resets existing sessions), reconcile cloud grant/revocation lifecycle, verify server-side uniqueness and first activation on synthetic accounts before production. #92/#93 owner setup dependency; no production data transferred.


- 2026-11-30 — ChatGPT, owner request #94: local Personel ↔ Kullanıcı one-to-one association. Existing unlinked active user can be linked to a unique active existing Personel; new account creation rechecks uniqueness in SQLite transaction after async hashing; no reassignment or duplicate even inactive. UI filters already-linked staff. Linking preserves historical employee ID, grants and password, revokes open sessions, audits action. Synthetic tests authored; CI pending. Cloud invite issuance remains separate; no production account or data changed.

- #94 follow-up: verified failed Windows run 46508401130 (27 fixture failures), corrected the synthetic staff fixtures in 74b6edc and 2350348 without relaxing validation. Cloud invite preflight now refuses inactive/missing-active profiles, stale local account status, role and grant changes, and repeated user IDs. Actual invitation issuance still not implemented; no production changes. Replacement CI pending.

- #94 Windows UX follow-up: use the same unique, active, unlinked Personel selection for individual linking and bulk account creation; malformed/duplicate IDs excluded, stale preflight gets an explicit Turkish error, new association audit gets a Turkish label. Widget test exercises selection, persisted link and session revocation. No cloud issuance or production mutation. CI pending.

## Reconciliation checkpoint

- Commit f956253 resolves the schema scanner false positive without changing persisted data or its inventory.
- Windows run 46514635074, retried after a SQLite native binary checksum mismatch: Dart analysis, full unit tests, isolated TEST rules, browser regression, responsive staff flows, receipt syntax and release compilation all succeeded; installer validation was still running when checked. HTTP integration succeeded.
- Main f9c6217 includes #92, #95, #96 and #100. Only the shared progress document overlaps; no application code changed in this reconciliation.
- Actual cloud invitation issuance and cloud account lifecycle synchronization remain incomplete; no production account or data changes.

## 2026-12-01 — Existing staff invitation transport continuation

ChatGPT claim on `chatgpt/personel-cloud-invite-issuance` following #94; separate from #104 stopped-sync repair. 120288e adds an unused typed transport seam that performs fresh owner password/TOTP, verifies the existing Windows device and restaurant via the protected owner-session RPC, revalidates the exact local link and grant payload immediately before one invitation call, validates the one-time receipt, and signs out without storing owner credentials. Unknown response is not retried. 39c8a18 adds fake-Supabase regressions for valid grant preservation, denied MFA/restaurant/device/stale grants, and lost or mismatched invite response. Tests authored; CI not verified yet. No production invites, role changes, local activation resets, or credential exports.

Release blockers: actual UI wiring and secure owner confirmation, synchronized active employee/authority gate and server-side employee-link uniqueness/lifecycle review, persistent outcome-unknown recovery (no blind reissue), permission/revocation propagation, #104 physical synchronization recovery, independent review and real owner-authorized activation test. Do not expose the transport in production before these are addressed. No duplicate migration or parallel competing frontend implementation.

- #105 follow-up, 2026-12-01: Windows run 46648525609 failed during Dart analysis due to a malformed generated regex and duplicated provisioning tail introduced in 120288e. Corrected in f5a7e14; comparison with main confirmed all original provisioning code remains byte-for-byte intact after removing the intended new method/import/messages. Added immutable local user ID to the in-memory plan (ea14fec), revalidation (c63d58a), and replacement-account regression (e96efab). Local ID is not included in invitationArgs. Read-only production metadata confirms owner-session RPC includes device, aal and restaurant fields. New CI pending; production UI still intentionally unconnected until sync readiness, durable uncertainty and server-side identity/lifecycle review. No production invite or data writes.
