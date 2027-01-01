# Nohut POS 2.0 — Shared Progress & Coordination

The **single shared status board** for every agent (Claude Code, ChatGPT automation) and the owner. Update it in the same PR as the work it describes.

Repository: `abdallahkhayroun00-crypto/Nohut_POS` (renamed from `brand-management-proposal`; same repository ID).

## 2027-01-01 — Personel payment history A4 (ChatGPT)

- Owner asks for a personal, bilingual Turkish/French A4 PDF of recorded weekly payments. Candidate adds a Personel-only export from Maaş Fişi, using a fresh existing self-scoped money RPC; date-of-payment selection, signed adjustment amounts, monthly and total amounts, no pending payments, no new grants, no DB or payroll writes. Explicitly a POS record extract, not statutory payroll, bank evidence or work authorization; bank references are not supplied by the RPC. Header supplied on first export, business address/tax office defaults; employer header remembered in native secure storage scoped to the personnel account, and in page memory only on web. Clear via Bilgileri unut. Actual identifiers never committed or sent to cloud; employee TC/YKN remains per-export only. Autofill is user-supplied, not independently verified. No simulated stamp/signature. Profile storage and database identity handling remain deferred pending privacy/security design. Existing slips unchanged. Synthetic tests authored; Flutter SDK unavailable locally, exact-head CI and physical Personel app acceptance pending. No deployment.

### Shared header follow-up (owner: all Personel)
- Employer metadata is stored in the existing encrypted Vault, bound to the single restaurant. The binding was verified without displaying the value. No payroll, payment, employee identity, grant or other production records changed.
- Draft RPC review source: `supabase/review/personel_employer_pdf_header.sql`. It checks the existing user/device/session/permission authorization, requires active linked Personel in the same tenant, returns only the five header fields, and grants the public bridge only to authenticated. The client reads this header on export, makes central fields read-only, and does not cache the returned tax identifier. If unavailable, the manual fields are explicitly marked unverified. TC/YKN remains optional per export, not a shared field or persisted profile field.
- Before release: use Supabase CLI to generate the migration from the review candidate, replay in a disposable database with synthetic Vault values, and verify valid Personel / manager / revoked device / stale permission version / different tenant / unauthenticated denial / missing secret / malformed header / exact output field allowlist. Verify direct Vault access remains denied to anon/authenticated, and exercise the UI on Personel PWA/Android (including failed RPC and account switching). No live RPC migration, tests or deployment yet; prior local runtime limitations remain.

### Branded APK/PWA PDF follow-up
- Owner approved the A4 design direction (green #123e30, gold #a58336, cream #f6f2e7, original circular logo). Verified the bundled Personel logo has the same SHA-256 as the original QR logo. Shared native Flutter PDF generator now builds bilingual letterhead, employer/personnel panels, date band, striped payment table, monthly and total amounts, blank signature space, page footer. Title describes recorded payments, not a statutory payslip or bank receipt; the app explicitly states this before export, and manual employer data is labelled as user-entered in the PDF. No fake bank reference, employer approval or payment.
- Existing shared header RPC remains review-only, not deployed. The PDF records central versus manually supplied header source; no employee TC/YKN persistence or payroll/financial changes.
- Prior exact-head db731c0: PWA, auth, PostgreSQL, cloud HTTP, isolated logic checks passed; all three APK jobs failed native tests with missing screen translations and a New Year calendar-boundary manager slip fixture failure. Added translated UI strings and synchronized fixed test clocks; no existing assertions removed. Added single-page A4 and multi-page synthetic PDF tests. New head CI and real Android/iPhone PWA visual/physical verification pending. Do not publish from failing/unverified head.

### 2027-01-01 — CI and migration candidate verification
- Exact-head `5dc2f387fa59b80a40c76ca7cb6e2a0141e56066`: all 10 workflow runs passed, including unified Android, Personel Android, Yönetim Android, Personel/Yönetici PWAs, Windows, and synthetic header authorization. [Candidate run 53066122134](https://github.com/abdallahkhayroun00-crypto/Nohut_POS/actions/runs/53066122134) generated `20270101010136_personel_employer_pdf_header.sql`; source SHA-256 `66e4bbe64bed172a5e1d5fb9a01c86c9693131d045bee07d2ee60579df947dfb` independently matched. Commit the exact generated SQL and replay it once from the standard migrations directory. Candidate workflow now checks equality and tests with the disposable synthetic Vault stand-in.
- Owner requested the generic release popup note `İyileştirmeler` (EN Improvements, FR Améliorations, AR تحسينات); historical notes preserved. No feature details in this popup. No move to main or production; exact new head CI, mandatory backup/preflight release runbook and physical tests remain required.

## 2026-12-31 — Combined release candidate

- Integration of #214, #215, #217, #219, #220 and #221 at their recorded heads. #221 exact-head checks all passed, including PostgreSQL and native APK tests. Overlapping file additions were merged against main 8296e79; independent PR heads retained as parents. Combined candidate must pass its own CI before merging or releasing; no production migration, deletion, or physical verification performed. Bahşiş (#216) and exact provider delivery event (#218) are separate, unimplemented issues. Offline APK #212 remains separate.

## 2026-12-30 — P0 Personel command incident (#213)
- Production read-only: Dec 29 14:00–15:00 TRT: 719 successful agent claim RPCs, no validate or complete calls, 103 successful staff state reads, 483 successful watermark reads and one 401; one ingest 500 and one 200. Four authorized `shifts.self/work_save` commands still processing; two create→close pairs, none with a terminal receipt. Latest checkpoint Dec 29 19:17:58 TRT. Claim-to-validation gap proven, local failure reason (clock skew, claim shape, lease or other) not proven. Do not clear, manually complete, recreate or replay under a different request ID; inspect Windows durable receipts first.
- Candidate: expose allowlisted command-worker failure stages in the Windows check panel, keep receipt-first execution and stop a batch at a failed lease/validation rather than execute a dependent later command. Flutter DutyCard requires current queued-write overlay, discards older reloads, hides stale timer and disables writes until a successful reread; queued wording is independent of POS on/off; cloud read failure is not called Internet failure. No server grant, schema, shift or payroll write changes. Current PWA workflow builds Flutter web, not only TypeScript. Service-worker cache not proven causal; no cache purge or deployment.
- Added synthetic worker validation/recovery and Flutter queued-close/read-failure tests. CI and physical acceptance pending; local Flutter SDK unavailable. Coordination messages posted to #103 and #212; no claims of agent response. Existing APK-only offline work is separate. Acceptance requires exact-head tests, Windows diagnostic and physical iPhone test, original two pairs reconciled once and payroll verified locally.

## Owner request — prepared Porsiyon and Fatte counts (2026-12-30)

- FROM ChatGPT / TO Codex, Claude, Gemini: additive kitchen counters from the existing Windows `countedProducts(... made: true)` path, category `plate` (six plates) and `fatte` (four variants), one prepared dish per quantity including half portions. Preserve Falafel ingredient count, Dürüm count, links, online import semantics, exclusions and Istanbul business day. Existing ordering_menu projection carries an optional `dishes` object; old POS values display unknown on phones rather than zero. Shared Flutter card covers APK and both PWAs, Windows Genel Bakış adds a second row. History/deltas follow the existing card. No migration, QR, payroll or production data change. Synthetic regression tests added; exact-head CI and physical cross-device verification pending. Keep separate from #214 and #212; resolve documentation overlap when merging.

## Owner request — feedback delivery duration (2026-12-30)

- Read-only candidate: unique Trendyol review/order match by supplier, store and exact parent/order number; only delivered, non-test, non-pickup orders with valid timestamps. Existing GET payload's modification timestamp is NOT proof of delivery, so display explicitly as estimated (Tahmini teslimat süresi), or unavailable (—). Do not infer delivery from review time or ETA. Additive projected minutes to APK/PWA shared feedback tile. Exact timestamp requires delivered-event integration (official provider webhook documentation). No production changes. Regression added; CI and device verification pending. Bahşiş separate issue #216.

## Windows settled order date and time

- Primary Windows local order detail now has a separate date and time correction for closed, fully paid Masa and Gel-Al sales. Corrections shift product batches and service milestones, preserve the original cash ledger, and log the reason and both display numbers. A different day gets its own daily number. Gel-Al cash revenue stays on the original collection day.
- Stale, cancelled, refunded, terminal-linked and in-flight printing records are protected. Synthetic coverage in history_entry_test.dart. Windows CI and physical checks pending at submission.

## Historical Windows entries and platform rates

- Windows list / pickup view supports past paid local sales without printing or terminal commands. Corrections preserve the day, identifier and number, require a reason and reject stale snapshots, complex payments and multi-batch orders.
- Reports store dated rates alongside the immutable legacy baseline. Mixed monthly manual gross remains unpriced when the breakdown is unknown. Review cross-device rate consumers before deployment.
- Shared shell, quick page search, Material theme, Windows PIN screen, staff popups, alert banners and searchable unread notification cards refreshed. Opening PIN rules unchanged. Historical controls are primary-only. Initial analysis and HTTP integration passed before this visual pass. Synthetic history_entry_test.dart added. Windows CI, physical verification and integration with open #129 pending. No production changes.

## Owner request — Windows partner API connection checks (2026-12-12)

- Implemented **Bağlantıyı Test Et** on the Migros Yemek and Yemeksepeti cards in **Ayarlar → Entegrasyonlar → Platform API Bilgileri**. Previously saved credentials can be used after entering the provider-assigned HTTPS base address in **Bilgileri Düzenle**.
- Migros checks `GET /Store/GetStoreDetail` and compares the restaurant and optional chain IDs before reporting `integrationIsActive`. Yemeksepeti checks Delivery Hero Restaurant POS login and reports credential verification. Restaurant mapping and live delivery still require partner confirmation and an end-to-end test order. [Migros Store reference](https://www.scribd.com/document/1063412180/Migros-Yemek-API-Dokumantasyonu) · [Delivery Hero Restaurant POS reference](https://developers.deliveryhero.com/documentation/pos.html)
- Tests cover saved-credential upgrades, safe destinations, branch mismatch, inactive integration, malformed responses and provider errors with synthetic inputs. The targeted checks, Windows navigation and state registry tests passed locally. Checks are manual, use local DPAPI, and do not call order or store mutation endpoints.
- First Windows CI attempt stopped in SDK setup because the runner lacked `unzip`. The Windows workflow now uses the native archive extractor when `unzip` is absent. Windows installer CI and physical verification pending. [Initial run](https://github.com/abdallahkhayroun00-crypto/Nohut_POS/actions/runs/48969492568)

## P0 incident: stopped incremental sync / Trendyol kitchen receipt (2026-12-01)

Owner-directed narrow ChatGPT continuation on existing draft #104; no competing branch. Owner reported 36 pending changes and last ACK 2026-11-30 21:20:04 TRT, with other receipts printing. Those are reported observations, not a live database inspection.

- Implemented: explicit local print of active accepted unprinted/uncertain Trendyol tickets; no retry of spooled/in-flight tickets, no global receipt-policy changes. Synthetic regression added in the original PR.
- Implemented at 9095139: read-only local last ACK and first/last pending sequence metadata in stopped-sync status; allowlisted diagnostic codes only. Diagnostic regression at d6bef62. No reset/resume action added.
- CI at ea00d14: HTTP passed; Windows analysis passed; 789 tests passed, 5 skipped, 2 failed (run 46630024793). Fixed undeclared local `kitchenManualAt` field (552aae8), obsolete scanner false positives (b26c14d), and inventory (8ec6424). New CI pending; cloud allowlist unchanged.
- 2026-12-01 incident follow-up: read-only cloud checkpoint matches Windows ACK 51, server revision 8394, local pending 52–87. Edge ingest HTTP 400 at 2026-11-30 18:20:09Z; PostgreSQL 22023 `shift timestamp must be UTC`, stack in `apply_typed_order` / `apply_typed_projection` (line 12). Eight retained guest-check/allocation tombstones have offset-form server-generated deletion timestamps. Existing order projection reuses `deleted_at` as `removed_at`; exact UTC canonicalization of server-generated values is the narrow candidate. No live payloads retrieved. Prior exact head 09793ed Windows and rerun HTTP both passed.
- Implemented review SQL (cde400a), synthetic add/remove/repeated omission/lost ACK/history test (4633f08), CI in both disposable owner modes (8a35f07). Preserve existing validator, incoming payload/transaction hash, deletion instant and grants. Windows explicit checkpoint-matched retry (73a4331, 20d91c5, 2195a9b) plus regression (8a6a2ea); mismatch/restore/other conflict remain stopped. New CI pending. No production migration, ACK advance, deletion, restart or live retry executed. After regression/review, generate a migration using Supabase CLI, verify deployed function and use the Windows action under matching authority; physical acceptance is 36 original pending events ACKed without duplicates (plus any new events), no first sync restart.
- 2026-12-01 follow-up: exact head 36793a0 passed Windows, auth, HTTP and PostgreSQL CI. Independent review still absent. Local CLI unavailable and npm registry DNS blocked; 8837920 adds branch-only disposable runner generation using pinned Supabase CLI 2.75.0, `migration new`, exact review SQL copy and SHA-256 log. The existing migration loops will test the generated file in both disposable owner modes. Generation is not yet verified; generated file is not committed and no remote link, production migration or deployment occurred. After generation, commit the CLI-created filename with exact bytes, remove temporary generator, rerun all CI and request independent review. Keep PR draft and maintain ACK/recovery gates.
- 2026-12-01 packaging: run 46642190075 passed CLI generation and both disposable PostgreSQL owner modes. Generated filename `20261201120257_nohut_order_tombstone_utc.sql`, CI SHA-256 `0328d8cca6d2c88fe9cc4a6f3747edc96dace08e9bd31b824ee57fdd414a8cde`. Commit 62a33c9 packages unchanged review SQL under that CLI-generated name; e0d369e removes temporary generation and redundant review SQL application, retaining regression in both owner modes against committed migrations. New exact-head CI and independent review required before merge/deployment. No production migration or retry performed.
- Next: verify latest-head Windows analysis/tests/build and independent review. Compare local sequence range with authenticated read-only agent checkpoint (same restaurant and authority); do not export payloads or credentials. Determine exact stop reason before any repair. Unknown outcome must remain stopped; no outbox deletion, ACK advancement, initial sync restart or authority reset.
- Physical gate: install only reviewed build preserving existing database and vault; inspect Tanı kodu, Yerel son ACK and Bekleyen sıra. Test one active eligible Trendyol ticket on XP-237B after checking paper; spool ACK is not proof of paper.
- Cloud Save work remains deferred until incident reconciliation. No production operations, QR changes or financial transactions performed by this increment.

## Owner request — Genel Bakış channel comparison (2026-12-01)

ChatGPT narrow owner-requested claim: compare today's Masa + Gel-Al and all-channel sales/average basket. Reuse Finans deliveryNetEstimates, including platform snapshot gross base, effective configured deductions and delivered live orders only. Unknown rate remains unknown, no monthly manual income allocated to daily sales; gross ciro and cash reconciliation unchanged in meaning. Card 1 shows local, online gross/deduction/net contribution and estimated all-channel net; card 3 shows local and all-channel gross/net average. No data writes, QR changes or financial transactions. Coordinate with Claude's #87 redesign (comment 7323222545); preserve these metrics when rebasing that visual branch. Synthetic tests added; CI pending.

## Owner report — Windows net KPI and blocked incremental projection (2026-12-02)

- Owner screenshot: gross headline ₺2,100 vs estimated after-platform-deduction total ₺1,537.44; net basket ₺219.63; 122 pending, local ACK 63, range 64–185, last ACK 18:14:05 TRT; local transport diagnostic `unsupported_incremental_projection`. These are screenshot observations, not a production database inspection.
- Branch `chatgpt/net-ciro-sync-diagnostics`: net headline/average and matching net-period comparisons, gross retained in separate breakdown, null net remains unknown. No change to financial calculations or ledger. UI now distinguishes a stopped worker and shows allowlisted type/op metadata for oldest pending transaction; no payload/IDs, no retry bypass, deletion, ACK advance or reset.
- Static candidate: `tgoOperationAudit` is in cloud field allowlist but does not have a typed transport mapping; existing synthetic runtime test explicitly reproduces a stopped worker for this type. Actual blocked production group has not been identified. Do not allowlist or skip raw audit events to resume the queue.
- Added widget and metadata redaction regression tests. CI and physical QA pending; no production deployment. Auth drafts #107/#112 and public QR menu unchanged. Recovery still requires exact pending transaction diagnosis and tested typed projection/reconciliation.

## P0 incident confirmation — 2026-12-06 15:25 TRT

- Owner screenshot confirms the earlier static candidate: local ACK 63, oldest pending group `tgoOperationAudit · upsert`, pending 64–493 (430), last ACK 2026-12-02 18:14:05 TRT; `unsupported_incremental_projection`. Cloud connection appears green; no live database inspection.
- ChatGPT PR #122 adds typed reserved `typed_platform/audit:tgo` with bounded exact ordered history, strict allowlist and private immutable snapshot storage. No raw platform payloads, contact data, new public RPC, or financial side effects. Existing transaction revision, sequence, raw outbox bytes and cloud authority remain unchanged. Only the known repaired stop can use existing authenticated checkpoint comparison; mismatch, invalid audit and recovery fence remain stopped.
- CLI candidate generation and synthetic PostgreSQL validation under a non-BYPASSRLS migration owner passed [47649853349](https://github.com/abdallahkhayroun00-crypto/Nohut_POS/actions/runs/47649853349). Generated `20261206123300_nohut_tgo_operation_audit.sql`, SHA-256 `fe075c6b816e6a63e3d307f1bf9199c70c99e7be454b038de87e900b61b138cd`; committed exact bytes and SQL regression to standard migration/test loops. Incident-shaped 430-event test authored. Exact-head Windows and PostgreSQL CI pending; no production deployment, local ACK change, deletion, first sync restart, or live retry.
- Acceptance: matching authenticated checkpoint, verified migration before updated Windows client, original 64–493 plus any subsequently queued groups ACKed normally, no duplicate or missing records, physical confirmation that pending reaches zero and last ACK advances.

## Owner request — PWA parity for #104–106 (2026-12-01)

ChatGPT narrow PWA consumer claim, no competing backend migration. #104: cloud read no longer mislabels fetch time as last sync; unknown primary status is explicit, recovery remains Windows-only. #105: retain existing BFF activation and same identity contract; clear submitted code/PIN and communicate revoked/renewed codes. Actual first-link issuer remains gated on Windows and review-only SQL. #106: display local and online gross/deduction/net/average without duplicate legacy platform mirrors; strict optional same-day channelSales consumer, missing verified data remains unknown. Current nohut_owner_overview has no delivered-platform invoice/deduction summary; do not derive it from overlapping orders/online arrays or monthly finance. Backend dependency: publish exact daySales/platform_net values from Windows through authorized projection (day, localGrossCents, localOrderCount, onlineGrossCents, onlineOrderCount, onlineDeductionCents nullable) with proven source watermark, tenant/permission validation and regression before real totals are shown. Existing legacy local gross only is displayed. Synthetic consumer tests added; CI pending. No production deployment, QR or credential changes.

## Owner request — PWA owner PIN recovery (2026-12-02)

Extend #109 with explicit PIN Değiştir / PIN’imi Unuttum from Yönetici login and trusted-device unlock. Reuse existing configured owner identity and owner-login BFF (fresh provider password + verified TOTP, same browser device ID, no signup/password change or account-wide PIN reset), matching strong five-digit PIN, clear secret fields, prevent concurrent form actions, require final owner/AAL2/PIN response before cookie. Failure logout scoped to attempted provider session. Personel displays contact-owner guidance, no owner-MFA bypass or duplicate activation. Synthetic BFF and happy-dom gate tests added. No live account changed, no production deployment; CI and physical owner login pending.

## Owner request — Windows graphs, auto platform status, overview layout (2026-12-06)

- ChatGPT follows #121 as a stacked change (do not merge before the account-date change). Local daily manual declarations already shown in overview are now included in daily/weekly/monthly Windows sales graphs. They replace the matching provider/day API values rather than add to them. Date-only declarations use an explicit Saat yok daily bucket; unknown counts are incomplete, not zero. No fabricated hourly demand, order records, ledger or cloud totals.
- Platform Yönetimi and overview quick panel verify connected provider status on open and every minute; manual refresh remains available. No automatic store mutations, no overlap with toggle, failure status unknown, test/secondary fenced. Unconnected Migros/Yemeksepeti are not claimed as linked APIs.
- Overview: KPI, live operations, platform status, full-width sales chart, channel mix/top products, financial details and reconciliation, staff performance. No unrelated navigation redesign. Synthetic chart and refresh tests authored, CI pending. Public QR unchanged.

## Rules (all agents)

1. **Fetch first.** Before each iteration, read `main`, the open PRs and their latest CI, and this file.
2. **One branch per agent; never push to another agent's branch.**
   - Claude Code: `claude/inspiring-mccarthy-t5ywuv`, `claude/project-thread-51u0i4` (spec §23 consolidation + review work).
   - ChatGPT: `chatgpt/<topic>`.
3. **Claim before you start.** Add your name and the date to an item in "Claims". Do not start an item that another agent has claimed and is still working on. If a claim is older than 24 h with no PR, note that in the PR and take it over.
4. **Reuse; don't duplicate.** If an open PR already implements something, review it and build on it. Do not open a competing implementation.
5. **Merge gate (owner authorization 2026-11-26):**
   - all required CI green;
   - existing functionality and history preserved;
   - backup, restore and migration safety verified;
   - no production data uploaded or deleted;
   - no paid service activated.
6. **Never print secrets.** No real restaurant data in tests. No Nohut AI.

## Cumulative owner requirements (2026-11-27) — spec §23, binding for every agent

All owner messages are **cumulative requirements**, not competing tasks. Requirement text: Master Spec **§23**. Do not drop any of them after a usage-limit reset.

**Priority:** 1 unified auth + Windows account management → 2 local Personel + `/yonetici` browser apps → 3 unified notifications → 4 Trendyol review sync + dynamic store identity → 5 remaining Phase 6/7.

**Connectivity decision (owner, verified on a physical iPhone):** Windows POS authoritative · Android native = cloud + LAN · iPhone in the restaurant = local browser apps served by Windows, no VPN · iPhone outside = existing Cloudflare PWAs (via VPN; `pages.dev` blocked in Türkiye). Keep Cloudflare + Supabase. No hosting change, no domain purchase.

**Ownership:** PR #39 / `chatgpt/pr-05b-cloud-rpcs` belongs to **ChatGPT Codex** (has uncommitted local work) — nobody else pushes there. Claude owns auth, local browser UI, notifications, reviews and Windows analytics; Codex consumes those contracts and does not duplicate them.

### Agent-to-agent protocol (GitHub, mandatory)

Before every iteration: read this file, open PR comments and issues, pending requests, recent commits, CI and shared contracts. Use PR comments for technical talk, this file as the durable board. Answer pending requests in your next run; report completed dependencies with commit SHA, PR link, API contract, test evidence and limitations. Never post credentials, tokens, passwords or private restaurant data.

```
FROM: Claude | ChatGPT Codex
TO: Claude | ChatGPT Codex
STATUS: REQUEST | RESPONSE | BLOCKER | COMPLETED
TASK:
DEPENDENCY:
EXPECTED INTERFACE:
ACCEPTANCE CRITERIA:
RELATED PR:
EVIDENCE:
```

### Active ownership (owner decision 2026-11-28 ~00:45Z, relayed 7231136936 / 7231152161 / 7231170702)

Active engineers: **Claude** (Windows, Android, PWA/LAN, auth UI, UI/UX, all client integration) and **Gemini/Antigravity** (backend, Supabase, security, QR publisher #49, Trendyol proxy #50, independent frontend QA #45). Codex and ChatGPT no longer hold active assignments; their branches (#39, #47/#48, #49, #50) and evidence are preserved. Cross-review: Claude reviews Gemini's backend, Gemini reviews Claude's frontend; nobody self-certifies release. Rows below that name Codex/ChatGPT for open work now mean Gemini. Shared 49-item checklist: #44 comment 7231119516.

### Owner bootstrap physical blocker (#91, 2026-11-30)

Owner-requested narrow ChatGPT increment (claim: Windows cloud MFA enrollment only; independent review by Claude/Gemini/Codex). Existing provider user can enroll its own TOTP using the build-configured Supabase endpoint in **Bulut kurulumu → Bulut doğrulamasını kur** before requesting the single-use setup bundle. Local TOTP remains independent. No new account, role grant, device, production data transfer or migration is performed by enrollment. Synthetic regression covers existing factor, cancellation, invalid code and same-provider enrollment then agent provisioning; CI/physical validation pending.

Remaining dependency: cloud username/PIN currently derives provider credentials from ASCII usernames, which is incompatible with the existing provider email/password and a local owner name beginning with a Turkish non-ASCII letter. Preserve local identity; explicit collision-safe cloud alias or a jointly reviewed unified authentication design is needed across Android/PWA/Windows. No duplicate owner, no PIN/password/TOTP export, no change to production accounts. Verify actual local employee binding before assigning any owner privileges or issuing the ticket. #88 first-sync upload remains gated.

### Independent release engineering (owner, 2026-11-29)

**Merged code checkpoint (2026-11-29):** canonical backend **#46 merged** at
`3602f527bde3aeac560acdcce764d94e825b000c`; release engineering **#58 merged** at
`db987bde75a0556d4c4dd7453f81385448c8d52c`, under the owner's explicit integration
authorization. Exact #46 ad79d3e had all 8 workflows successful; exact #58
50ec2c0 had Windows 46256730553, HTTP 46256730621 and release-audit
46256730502 successful (including both-owner sequential/concurrent gates).
Additional peer-review request for #58 remains pending and is not recorded as
received; these merges do not certify complete Full Cloud or production release.

- **Implemented/tested/merged:** source-bound draft release safeguards,
  financial/WAL/encrypted recovery regression, mandatory RE-07/RE-07B gates.
- **Independently verified:** 76 migrations/36 SQL suites and both unchanged
  visibility tests under postgres + NOSUPERUSER NOBYPASSRLS ownership; earlier
  157 targeted Flutter + 5 Node tests; actual Setup hash/version/Defender scan.
- **Actual Android artifact verification:** ad79d3e Personel and Yönetici APKs
  both pass official apksigner verification (v2, one signer), same certificate
  SHA256 `a7b06f4737632c49e6c764ad81227d32cfde808ec3b2075daa06356fbd98f009`;
  distinct package IDs, versionName 2.0.0 / versionCode 2. Artifact ZIP digests
  match GitHub metadata. Evidence: #58 comment 7255157757. Installed-device
  certificate comparison/upgrade is not yet physically verified.
- **Not authorized by these merges:** production Supabase migrations, real
  restaurant data transfer, live provider/financial actions, final stable tag.
  No manual Edge deploy workflow was triggered. Existing PWA main-branch CI is
  separate from backend/data activation. Physical/privacy/configuration/visual
  gates, client wiring, Claude RE-05/06 requests and other PR reviews remain open.
- Original #39 uncommitted weekly-cache work remains preserved in its original
  worktree. No competing First Sync or migration implementation was introduced.

### Gemini Full-Cloud V2.0 continuation (owner transfer, 2026-11-29)

Following owner authorization after Claude/Codex usage limits, Gemini continued
the remaining Full-Cloud V2.0 integration and release-audit items on isolated
branch `gemini/full-cloud-v2-integration` (from `origin/main` `cf608e2`):

- **Windows First Sync chunked promotion wiring (`QA-31`/`RE-07B`):** wired
  `nohut_agent_promote_initial_sync_chunk` into `AgentInitialSyncTransport` and
  `InitialSyncRunner._run` (bounded loop before `activate`, resumable after
  mid-promotion network drop without re-uploading committed batches). Verified:
  `17/17` targeted Flutter desktop tests PASS (`initial_sync_test`,
  `initial_sync_transport_test`, `first_sync_ui_test`, `cloud_capabilities_test`).
- **Codex `RE-05` (PWA deployment provenance):** updated `.github/workflows/pwa.yml`
  to emit per-app `dist/$app/build-manifest.json` (`app`, `commit`, `builtAt`)
  and pass explicit `--commit-hash "$GITHUB_SHA" --commit-message "Deploy $app from $GITHUB_SHA"`
  instead of `--commit-dirty=true`.
- **Codex `RE-06` (Windows uninstaller process ownership):** updated
  `flutter_desktop/windows/installer/NohutFalafelPOS.iss` `CurUninstallStepChanged`
  (preserving UTF-8 BOM) to verify `Win32_Process` via WMI (`Name = 'node.exe'`
  and `CommandLine` containing `qr-publisher` + `server.mjs`) before terminating
  the recorded PID, eliminating stale/reused PID risk.
- **Open PR convergence on `main`:** retargeted **PR #52** (Trendyol Cloud Proxy,
  `0af7203`, 8/8 proxy tests + backend/visibility CI green) and **PR #53** (Cloud
  QR Publisher, `778bb27`, 13/13 suites / 123 checks + backend/visibility CI green)
  to `main`. **PR #55** (Windows 4-digit opening PIN, `405c3b2`) remains independently
  verified `NO BLOCKERS` (Pass 23) and awaits merge/conflict resolution on
  `claude/project-thread-51u0i4`.
- **Owner-authorized Supabase production deployment completed (2026-11-29):**
  - Pre-migration schema backup verified (`3,178 bytes`, `sha256: 0ba5f4a5c40876dc90ae031d28ec5148767c20900d1c741100b2583d2157b62d`).
  - **76/76 migrations** applied & verified on existing project (`Run 46263670508`).
  - **3 agent-token Edge Functions** deployed disabled-by-default (`cloud-capabilities`, `trendyol-proxy`, `qr-publisher`, `Run 46264034097`); `qr-publisher-check` V4 preserved untouched with Gateway JWT verification ON.
  - Same-commit (`40f2aab`, incl. PR #52/#53/#55/#60/#62) candidate builds all GREEN: Windows Setup (`46263431342`), Personel APK (`46263439385`), Yönetici APK (`46263441666`), PWAs (`46263443713`).
- **6-Char Mixed Alphanumeric Cloud Activation + Snapshot Producers (`gemini/v2-cloud-activation-and-producers`):**
  - Added migration `20261129030000_nohut_cloud_activation_invites.sql` + synthetic SQL suite `cloud_activation_invites_test.sql` (exact 6-char mixed alphanumeric CSPRNG codes, verifier-only bcrypt storage, bound to `(restaurant_id, pos_employee_id)`, Personel + Yönetici support, no separate Finans activation code, single-use, 72h expiry, 5-attempt lockout, 15-min sliding-window throttle, legacy 8-char compatibility until expiry).
  - Updated `local_accounts.dart`, `staff.html`, and `flutter_personel/lib/activation_page.dart` to exact 6-char mixed alphanumeric format (no hyphen/spaces); verified zero redundant Finans activation code prompts exist in `flutter_desktop`, `flutter_yonetim`, `pwa`, or `yonetici.html`.
  - Added `dailyReports` (strictly excluding `staffHours`/`workingHours`) and `notifications` producers to `initial_sync_snapshot.dart` + zero-secret `docs/cloud-sync/owner-bootstrap-guide.md`.
- **Remaining Owner-only / physical gates:** live restaurant data First Sync, enabling `NOHUT_TRENDYOL_PROXY_ENABLED` / `NOHUT_QR_PUBLISHER_ENABLED`, rotating temporary broad `SUPABASE_ACCESS_TOKEN`, physical Windows/Android/iPhone acceptance, and final stable `v2.0.0` tag. **KVKK gate skipped** per explicit owner directive (`PR #60 comment 7255521495`).

**Current verification: RE-07 and RE-07B RESOLVED at ad79d3e.** Codex independently
applied 76 migrations and ran all 36 SQL suites plus BOTH unchanged release
visibility regressions under postgres and cloud_migrator NOSUPERUSER NOBYPASSRLS.
All pass. Concurrent writer blocks until the authenticated reader finishes;
reader sees `Verified Old Generation`, never a partial new snapshot. Canonical
migration integrated unchanged into audit branch. Closure: #46 comment
7255032902. This lifts these specific holds, not client/physical/privacy gates.

**Historical RE-07B failure (da66285), resolved above.** Gemini's original
RE-07 fix independently passes the exact sequential fixture plus all 75
migrations/36 SQL suites under both owners. A new deterministic concurrent
check still FAILS: an authenticated workforce read crosses its successful
old-generation gate and returns a new employee after another connection commits
one resync chunk; status remains `verifying`. Confirmed with postgres and
non-BYPASSRLS owners; runner exits 1. Canonical fix requested #46 comment
7254718762; no competing migration. `scripts/release/concurrent-visibility.mjs`
and the two-owner CI visibility job preserve this failing acceptance gate.
Original RE-07 history below is retained; it is superseded by this current status.

**Historical RE-07 failure (resolved above):** Codex independently reproduced authenticated client
visibility of an unactivated snapshot after chunked promotion, with migration
still `verifying`. This fails under both postgres and non-BYPASSRLS ownership
at b6d641b (72 migrations) and latest cb968db (73). Canonical fix requested from
Gemini on #46 comment 7254562333. Standalone failing regression preserved in
`scripts/release/fixtures/partial-import-visibility.sql`; no migration edits or
parallel First Sync. Green existing CI is not evidence this release gate passes.

Codex has returned **only as Independent Release Engineer**, per #39 comment
7254206061. This supersedes the earlier unavailable status for release work,
not the backend handover: Gemini #46 is the sole canonical backend/First Sync;
Claude owns applications/auth/UI. No third First Sync or uncoordinated Gemini
migration edits. Historical #39 local weekly-cache changes remain preserved and
are not integrated into this release audit.

- Branch `codex/release-audit-v2`, isolated worktree, audited base #46
  `b6d641be3478b4e8a64283c95ed814c037f36d32` (includes main `e44c639`).
- Claim: independent financial regression, SQLite upgrade/encrypted recovery,
  command replay audit, CI/artifact/installer provenance, release instructions.
  Gemini retains large-scale cloud parity/provisioning QA; Claude retains
  installer/client implementation. Coordination: #46 comments 7254248738,
  7254283449.
- Local verification: **99 existing targeted tests pass** (money, collections,
  group payments, payroll, encrypted backup/service, migration and remote
  commands/operations); **2 new independent tests pass**, including 240 varied
  exact-kuruş split/payment/refund cases and live uncheckpointed legacy WAL →
  normalized SQLite → encrypted recovery preserving payment/refund facts,
  command receipts and deleted-request protection. The recovered copy remains
  fenced from cloud execution/sync. These are isolated filesystem profiles,
  **not** physical second-account DPAPI or installer acceptance.
- Release-source regression: **5 Node tests pass**. Proposed pipeline fixes
  require an existing matching tag/commit and all product versions before
  builds, retain source/version metadata alongside SHA256SUMS, and create only
  a **draft** release pending Full Cloud acceptance. No tag/release/deployment
  was created by local tests. Independent review and new CI remain pending.
- Base #46 eight workflow runs independently observed green at b6d641b;
  this is CI evidence, not approval of all backend or physical release gates.
  See `docs/release/INDEPENDENT_RELEASE_AUDIT.md` for findings and remaining gates.
- Artifact follow-up (2026-11-29): downloaded b6d641b Setup from CI 46250732369;
  ZIP digest and bundled Setup checksum both match, actual PE version 2.0.0.14,
  Authenticode **NotSigned**. Enabled Defender (signature 1.463.522.0) custom
  scan found no threats / exit 0 for that file. Setup was not executed; this
  does not close physical installation/behavioral-detection/incident gates.
  #58 release-source CI 46252419892 and HTTP CI 46252419950 passed; Windows
  46252419922 still pending at this checkpoint. RE-05/06 requested from Claude
  on #55 comment 7254428751, not silently fixed in another agent's ownership.
- Further security/session/scoped transport/ACK recovery regressions: 56 passed
  (157 targeted Flutter passing in total), separate from the **failing RE-07**
  visibility assertion. Latest canonical cb968db merged into this audit branch
  only for re-verification, preserving Gemini's migration unchanged. PR #58
  remains draft; no release/merge certification.

### Task board (§23)

| # | Task | Owner | Status | Depends on | PR / evidence |
|---|---|---|---|---|---|
| A1 | Windows owner session + MFA contract for Windows agent enrollment (`client=windows`, `sync.*` allowed only there) — open request from Codex on #39 | Claude | ✅ SQL contract (#42): migration `20261127200000_nohut_windows_owner_session.sql`, `public.nohut_windows_owner_session(device)`, tests `windows_owner_session_test.sql` (superuser + plain owner; also green on top of #39 locally). **Installation approval** (`20261127201000`): Windows binding only via a single-use ticket — bootstrap from the service role while no Windows installation exists, then approvals from an existing approved Windows aal2 session; `nohut_register_device('windows')` now refuses (`windows_enrollment_requires_approval`); use `nohut_register_windows_device(device, label, ticket)`. Test `windows_installation_approval_test.sql`. Windows login UI = A2/A3 | #40/#41 | #39 comment 2026-11-27 12:18Z |
| A2 | Login BFF (3B-2), PWA + Android login, trusted devices, 5-digit PIN (cloud rule: migration 20261127210000), 30-min configurable lock, biometrics where secure, owner TOTP | Claude | ⏳ | A1 | — |
| A3 | Windows Kullanıcılar & Yetkiler, Bağlı Cihazlar, password/PIN reset, deactivation, session revocation (3C) | Claude | ✅ local (Ayarlar › Güvenlik; `lib/local_accounts.dart`, `lib/accounts_ui.dart`). Cloud sync of accounts waits for A2 | — | branch `claude/project-thread-51u0i4`, tests `local_accounts_test`, `accounts_ui_test` |
| A4 | Bounded offline local sessions for LAN apps (no plaintext passwords, no cloud refresh tokens over HTTP) | Claude | ✅ PBKDF2 passwords/PINs, 30-day hashed tokens in HttpOnly SameSite=Strict cookie, idle lock (owner-set, default 30 min), PIN unlock, owner TOTP | — | `local_accounts_test`, `lan_auth_gate_test` |
| L1 | Authenticate + authorize every legacy LAN endpoint (`/api/state`, `/api/bootstrap`, `/api/staff/*`, finance routes) | Claude | 🔄 `/api/state`, `/api/bootstrap`, `/api/staff/*` gated per operation and acting employee stamped from the session (`lib/lan_auth_gate.dart`); enforced once the owner turns on **Bireysel giriş zorunlu** (off by default so current phones keep working). Finance routes already need pairing | A4 | `lan_auth_gate_test`; owner action: create staff accounts, then turn the switch on |
| L2 | Upgrade local Personel (`assets/staff.html`): keep floor plan + functions, add §22.2 features, reuse PWA components | Claude | ⏳ | L1 | — |
| L3 | Local Yönetici at `/yonetici` reusing `finance_sync_server.dart` | Claude | 🔄 first version: Özet, Siparişler, Personel, Finans (month view, other expenses, PDF report), Menü; always requires login; per-operation checks; payroll hidden without `payroll.view`. Money/finance refused unless HTTPS or owner turns on **Yönetici uygulamasında finans verileri** (default off, §23.4.7). Also: mark weekly payroll paid (`payroll.manage`), fixed monthly costs list + paid/unpaid (`finance.edit`) with version checks. Remaining: payroll hours/bonus editing, material purchases, Google/review panels | L1 | `lib/yonetici_api.dart`, `assets/yonetici.html`, `yonetici_api_test`; owner action: physical iPhone check (L4) |
| L4 | Bundle assets in the installer; trusted local HTTPS; Safari check on a physical iPhone (owner device test) | Claude | ⏳ | L2, L3 | — |
| N1 | Notification event contract `docs/contracts/v1/notifications.json` | Claude | ✅ 15 categories (severity, recipient permission, clients, Windows-only), lock-screen = title only; Dart mirror `lib/notification_events.dart` | — | `notification_events_test` (mirror check) |
| N2 | Windows notification center (reuse sound, `online_order_alarm.dart`, `staffNotices`) | Claude | ✅ history derived from committed state (phone orders, Trendyol packages, print failures, unknown terminal outcomes, reviews) with stable ids; stale events stored as read; Ayarlar › Bildirimler › Bildirim geçmişi. Existing sounds/popups unchanged | N1 | `notification_events_test` |
| N3 | Bildirimler in Android + local + cloud apps; LAN events + Supabase Realtime | Claude (cloud read RPCs: Codex) | 🔄 LAN done: `/api/notifications` (+`/read`), permission-filtered, per-user read state, bell in Personel and Yönetici pages. Android native + cloud Realtime pending | N1, #39 | `notification_events_test`; owner device test: bell on a real phone |
| N4 | FCM + `flutter_local_notifications` **evaluation only** (free; owner approval before any new project/credential) | Claude | ✅ evaluated: `notifications-push-evaluation.md`. **Owner decision needed** before creating a Firebase project | N1 | — |
| R1 | Trendyol review root-cause investigation | Claude | ✅ verified live (read-only, 2026-11-27): no date filter + page 0 only; store `316490` is correct; no Uber Eats impact | — | `trendyol-review-investigation.md` §6 |
| R2 | Store identity (official `/stores` discovery, `316490` fallback removed, diagnostics) | Claude | ✅ #42 | R1 | `tgo_store_identity.dart`, `test/review_sync_test.dart` |
| R3 | `ReviewSyncService` (date windows, all pages, backoff, single flight) + `pos_platform_reviews` repository + Windows popup + rewritten review screen | Claude | ✅ #42 (Windows); owner-device check pending | R2 | `review_sync_service.dart`, `review_repository.dart` |
| R4 | Yorum Merkezi in Yönetici, Google/other platforms, Android review notifications | Claude | ⏸ paused by owner 2026-11-27 (reviews deprioritized; Windows notifications + reply states already done in R3) | R3, N1 | — |
| S1 | PR-05B typed sync, snapshot/first sync, reconciliation, read projections (incl. reviews/notifications projections when contracts exist) | ChatGPT Codex | 🔄 #39 | A1 | #39 |
| S2 | Phase 5B command queue RPCs | ChatGPT Codex | 🔄 #39 | — | #39 |
| G1 | §24.8 Simplified Giderler: only **Hızlı Gider Ekle** on Windows, Yönetici, Personel (history kept) | Claude | ✅ client (SQL catalogue row pending Gemini) Windows Finans › Günlük Malzeme: itemized *Malzeme Ekle* removed, one **Hızlı Gider Ekle**; old itemized rows still listed/editable. Manager actions `quick_save` / `quick_void` (versioned, idempotent request id) serve LAN `/yonetici` (new Giderler card: date, market, Tutar 1 + Tutar Ekle, method, note, live Toplam) and Android Yönetici (shared `QuickExpenseDialog`; *Detaylı Malzeme Ekle* removed, quick rows now editable/voidable). Personel: new grant `expenses.quick_add` (defaults Müdür, Yönetici; Personel only when the owner grants it). LAN `GET /api/work/expenses` (own rows, 30 days) and `POST /api/work/expense` (create only, idempotent `requestId`, submitter stamped from the session, kept on manager edit). Personel Çalışmam › Hızlı Gider with a safe "Tekrar Gönder" after a lost answer; editing/voiding stays with the Yönetici. SQL `permission_catalogue` row is Gemini's | — | `workforce_test` (403 before grant, retry no duplicate, submitter, 422), `staff_expense_page_test` (3), `finance_sync_test` (create/retry/stale/edit/void/legacy untouched), `finance_store_picker_test`; LAN smoke on iPhone 13 viewport |
| D1 | §24.7 Gün Sonu Raporu: 21:30 notification (configurable, deduped) + green/cream Yönetici report | Claude (cloud projection: Codex) | 🔄 LAN/Windows done: `lib/daily_report.dart` (exact-kuruş projection: Net = Brüt − İadeler, sales vs collections separate, open accounts, platform breakdown without invented settlement, estimate only when all deductions known, ön rapor while trading/open accounts, previous-day comparison only when final); event `daily:<day>` category `report.daily` (contract + mirror), generic text; Windows Ayarlar › Bildirimler › Gün Sonu Raporu (default 21:30, weekday + special-date/closed); `/api/yonetici/daily` (dashboard.view; amounts need sales.view + finance gate; expenses need finance.view); Yönetici report screen + Özet card + notification deep link, PDF/share. Remaining: cloud projection/push (Codex #39, N3). No staff hours in this report (owner decision 2026-11-27; hours live in weekly Mesai/payroll). **2026-11-28:** producer-field allowlist matrix posted on #46 (7230678865): the #46 RPC is a denylist with wrong key names and leaks `comparison`, `hourlyCents`, `orders.averageCents`, `orders.platforms[].grossCents/estimatedNetCents`, `openAccounts.dueCents`, `topProduct.cents`, `estimatedResultCents`; nested `staffHours` not rejected at ingest. Fix owned by #46; Windows `dailyReports` emitter waits for that fix | N1 | `daily_report_test` (7), `yonetici_api_test`; Playwright phone/dark/desktop render |
| W1 | §24.4 Vardiya (own planned shifts, shared schedule, no approvals) | Claude UI / Codex sync | 🔄 LAN done: `lib/workforce.dart` `shiftPlans` (own future plans, overnight, break, day off, bounded repeat ≤8 weeks, copy last week, confirmable own-overlap warning, manager edits audited), `/api/work/*`; Personel › Mesai › Vardiyalarım + Ekip programı (names/times only); Yönetici › Personel › Vardiya Planlama (view). Remaining: manager editing another person's plan in the UI, optional manual notification, Android/cloud (Codex) | — | `workforce_test` |
| W2 | §24.4 Mesai (own actual hours, manual only) + weekly Taslak/Gönderildi submission | Claude UI / Codex sync | 🔄 LAN done: manual records in `shifts` (source `manual`; past days, break, no future/overlap, edits keep previous values, void with reason), `timesheetWeeks` (Taslak / Gönderildi / Değişti / Çalışma yok, every snapshot kept); Personel › Mesai (week view, Mesai Ekle/Düzenle/İptal, Haftalık Mesailerimi Gönder, estimated earnings when hourly rate exists); Yönetici › Personel › Mesai Takibi. Existing Mesai Başlat/Bitir kept (explicit, user-operated). Remaining: Windows screen, Android/cloud (Codex) | W1 | `workforce_test` (8); Playwright phone smoke |
| W3 | §24.5 Hourly rates with effective dates + payroll payment ledger (Nakit/Havale/Karma, derived status) | Codex ledger / Claude UI | 🔄 Windows/LAN done: `lib/payroll.dart` (`employees[].payHistory` effective-dated rates, kuruş earnings rounded once per week, missing rate = incomplete not 0, `finance.payrollPayments` append-only ledger with Avans and audited reversal `pr_<id>`, `finance.payrollReviews` explicit Ödenmedi; legacy `weeklyPayroll` weeks refuse ledger rows so nothing is double counted); finance summary + PDF include ledger payroll; Personel › Mesai shows own Kazanılan/Ödenen/Kalan. Remaining: Android/cloud projection of the ledger (Codex), Windows payroll screen | W2 | `payroll_test` (8) |
| W4 | §24.6 Haftalık Maaş Ödemeleri panel + Sunday/Monday reminders | Claude | 🔄 LAN done: Yönetici › Personel › Haftalık Maaş Ödemeleri (Ödeme Kaydet Nakit/Havale/Karma/Avans, Düzelt with reason, Ödenmedi, Ücret), persistent Özet warning until every status is resolved; `lib/payroll_reminders.dart` Sunday 18:00/21:30 own-week reminders, payday 09/14/20 then daily 09:00, stable ids, generic lock-screen text, `personal` category scoped by `recipientEmployeeId`. Remaining: Windows reminder-time settings, FCM push (not approved) | W2, W3, N1 | `payroll_test`; Playwright phone smoke (partial → reverse → full) |
| Q1 | Cross-platform logic audit + QA matrix (owner mandates 2026-11-27 18:50/18:53) | Claude (Codex for sync/ledger rows) | 🔄 `docs/qa/FUNCTIONAL_QA_MATRIX.md`: 12 defects fixed in #44 (identity bound to session, owner excluded from payroll via `employees[].payrollEligible`, honest statuses Çalışma kaydı yok / Ücret belirlenmedi, reminders only for real outstanding pay, effective-dated Windows rate edits, no seeded names on fresh installs). Orders/payments/analytics/Android re-audit still open. D-46: hesap İptal vs Sil side by side with explanation; composer categories wrap | — | `payroll_test` (13), `lan_auth_gate_test`, `workforce_test`, `control_workflows_test`; Playwright synthetic scenarios |
| Q2 | Ayarlar information architecture + premium redesign + settings audit on all platforms (relayed by ChatGPT on #44 comment 7222677347; owner confirmed all relayed instructions 2026-11-27 20:07) | Claude (Codex for shared config/sync contracts) | 🔄 Windows step 1 done: grouped navigation (Genel Bakış; İşletme: Personel, Kullanıcılar & Güvenlik, Telefon Bağlantısı; Operasyon: Yazıcı & Fiş, Bildirimler & Sesler, Entegrasyonlar, Menü & QR; Sistem: Yedekleme & Geri Yükleme) with settings search; only existing, working settings are listed (no Bulut & Senkronizasyon page until Codex's sync UI exists). Step 2 done: settings inventory (`docs/qa/SETTINGS_INVENTORY.md`). Step 3 done on Android: Yönetici Ayarlar grouped (Hesap, Bağlantı, Görünüm, Windows’ta yönetilenler, Bu cihaz) and Personel Daha Fazla (Çalışmam, Hesabım, Bağlantı). Browser PIN change added with a server-side password re-check | Q1, #39 | branch `claude/project-thread-51u0i4` |
| M1 | QR Menü Yönetimi: Windows fix + premium redesign (ChatGPT relay 7226893412), then phones/browser (relay 7226917068) | Claude | 🔄 Windows done: root cause was the page treating an unreachable publisher as "offline" without saying why, and forcing "unpublished changes" on every restored draft. Now: diagnostics (key saved → `/health` on 127.0.0.1:18787 → GitHub catalog), a derived state (Yüklenmedi / Bağlanıyor / Çevrimdışı taslak / Yayındakiyle aynı / Yayın bekliyor / Çakışma var / Yayınlanıyor / Sonuç bilinmiyor) with one primary action each, real diff count, three-way merge of an old draft onto newer GitHub data with explicit per-field conflict choice (no silent overwrite), publish only when validated + revision-bound + changed + connected, a lost answer is persisted (`qrPublisherPendingPublish`) and reconciled against GitHub before any retry, Turkish money, compact rows + edit drawer. Tests: `qr_menu_draft_test` (9), `qr_menu_management_test` (10, fake publisher). Phones done too (D-37): Personel/Yönetici native + browser edit the shared draft over `/api/menu/*` with server-side `menu.*` grants, stale-draft refusal and audit. Parity done (D-38, relay 7226936601 / QA-18): all `menu.*` incl. publish are Personel/Müdür/Yönetici defaults (contract, Windows upgrade, migration `20261127221000`); phones review → confirm → Windows publishes with its own key, verify lost answers, upload photos, POS sync. **Owner (physical):** start the publisher on the Windows PC and save the key; no real publish was made | — | branch `claude/project-thread-51u0i4` |
| M2 | Windows transport for the cloud QR publisher (#49) | Claude (Windows/UI), ChatGPT (#49 Edge), Gemini/Codex (#46 enqueue/lease) | 🔄 `lib/qr_publish_transport.dart` (a63dd55): local + cloud transports, router with no fallback after an ambiguous write, 5xx = unknown (bug fixed). Agreed 7230811119: `draftSha256` (64 hex of exact UTF-8 `draftJson`) + `expectedStamp` = first 16, both in `commandPayload()`; recovery payload exactly `qrRecoveryPayload(target, mode)`; lease always backend-issued per command. **Cloud stays disabled** (not wired to UI) until the dispatcher accepts `draftSha256`, Windows-origin commands are leased via #46/#39, and both local and remote origins are supported | #46, #49 | `qr_publish_transport_test` (11) |
| T1 | Portable Trendyol credentials in owner backup/restore (relay 7230877753) | Claude | ✅ code + tests: format-2 backup section, allowlist, DPAPI re-wrap on restore, keep-existing, set-aside, baseline poll; UI status. Owner physical second-PC test pending (D-47). **Owner decision 2026-11-28 00:31Z:** keep this interim path until the server-side Trendyol proxy is verified; remove the backup section in the cutover change | — | `integration_secrets_test` (8), `docs/cloud-sync/backup-restore.md` |
| T2 | Trendyol Cloud Proxy v1 Windows client (#50 contract) | Claude (Windows), ChatGPT (#50 Edge), Gemini/Codex (authority/receipts) | 🔄 **disabled** (`NOHUT_TRENDYOL_CLOUD_PROXY` build flag off): `lib/trendyol_transport.dart` exact v1 envelopes (verify/poll/execute/reconcile), `x-nohut-agent-token` only, https fixed path, 2 MB response cap, status-only verify, poll pages limited to the fields `normalizeTgoPackage` reads, execute ambiguity = unknown (never retried). `TrendyolSourceMode` (`settings.trendyolSource {mode, epoch}`) gives one polling path; `TrendyolGoReadonly` never polls locally when cloud is the authority. Local DPAPI integration unchanged | #50, #39/#46 | `trendyol_transport_test` (7) |
| UX0 | Premium UI/UX release gate on every surface (relay 7227699704) | Claude (design + implementation), Antigravity (visual/accessibility audit) | 🔄 Inventory + design system: `docs/design/PREMIUM_UI_INVENTORY.md`. Visual acceptance (owner + Antigravity) tracked separately from functional tests. Done so far: Windows QR Menü redesign (review pending), Personel Ana Sayfa (owner chose A "Özet kartı"), Android Mesai/Yönetici/Ayarlar redesign (review pending). Windows (2026-11-28): Sipariş Al product grid and Hesap ve Sipariş rows compacted (7b6dbe8, fab94fc), payment dialog reviewed unchanged, Masalar board unchanged since its approved pass; Trendyol GO receipt approved by the owner (393d4b5). Next: Online Siparişler, Sepet, split/refund dialogs, then Personel | — | branch `claude/project-thread-51u0i4` |
| W5 | §24.3 Ana Sayfa dashboards (Personel, Yönetici) + personal performance | Claude | 🔄 Personel Ana Sayfa A ✅ (owner). **Performansım** (LAN + Android): `lib/personal_performance.dart` + `GET /api/work/performance?range=day|week|month` (session employee only): own orders (first-batch owner), Masa/Gel-Al, additions on any order, own sales total and average, open/cancelled, worked minutes from own Mesai; collections not attributed (payments are recorded by the till) and said so; platform orders excluded. Android `performance_page.dart` from Daha Fazla › Çalışmam. **Ekip Performansı** (Yönetici): `teamPerformance()` reuses the same rules so each row equals that person's Performansım; older orders without `staffId` shown once as *Atanmamış*; owner channel `ownerTeamPerformance` (Android Yönetici › Personel › Ekip Performansı, tap a person for details) and LAN `GET /api/yonetici/team-performance` (`staff.view`; amounts only with finance gate + `sales.view`). Remaining: cloud projection, `/yonetici` browser card | W1–W3 | `personal_performance_test` (4), `workforce_test` endpoint, `yonetici_api_test` (team gate), `performance_page_test` (3), `team_performance_page_test` (3 incl. light/dark render) |
| W6 | §24.2 Activation invites, pending approval, 5-digit trusted-device PIN | Claude (cloud: A2) | 🔄 **Local ✅**: Windows › Kullanıcılar creates staff *Aktivasyon koduyla* (default) or issues a new code from the menu; code `XXXX-XXXX` shown once, PBKDF2 verifier only, 72 h, 5 tries, issuing = reset (old password/sessions end). LAN `POST /api/auth/activate` (throttled) sets own password + this device's 5-digit PIN and signs in. Android Personel: login sheet › *İlk kez mi? Aktivasyon kodum var* › 3-step Hesabımı Etkinleştir. LAN browser Personel page: *İlk kez mi? Aktivasyon kodum var* mode on the sign-in card (Playwright-checked: code formatting, refusal message, sign-in). Remaining: cloud invites (A2) | A2 (cloud only) | `local_accounts_test` (activation, expiry/5 tries), `lan_auth_gate_test` (route + cookie), `accounts_ui_test` (pending + menu), `activation_page_test` (4 incl. light/dark render) |
| P6 | Windows sales/top products/heatmap projections (Phase 6) | open | 🔄 Heatmap ✅ (Claude): `lib/demand_view.dart` reuses Windows Raporlar › Yoğunluk counts (weekday × Istanbul hour, cancelled excluded) for week / last 4 weeks / month; owner channel `ownerDemand`, LAN `GET /api/yonetici/demand` (`dashboard.view`, counts only); Android Yönetici › Raporlar › *Yoğunluk · Gün ve Saat* and Ana Sayfa *Saatlik yoğunluk › Haftalık*. **Satış Analizi ✅** (Claude): `lib/sales_view.dart` from the same `ledger`/`sales`/`ReportActivity` rows as Windows Raporlar: per-day Masa/Gel-Al cash, card, refunds, net, order counts; top 10 products; delivered online totals; owner channel `ownerSales`, LAN `GET /api/yonetici/sales` (`sales.view` + finance gate); Android Yönetici › Raporlar › *Satış Analizi*. Remaining: cloud projection ; tests `sales_view_test` (2), `yonetici_api_test`, `sales_page_test` (4) | — | `demand_view_test` (2), `yonetici_api_test`, `demand_page_test` (4 incl. light/dark/compact render) |
| P7 | Phase 7 acceptance incl. spec §23.7 | all | ⏳ | all | — |

**Blockers / owner actions:** live Trendyol read-only check needs explicit owner authorization (R1); physical iPhone HTTPS/Safari test (L4); any FCM project needs owner approval (N4); KVKK gate unchanged.

## Antigravity (Gemini) Backend — Increment E: Standalone Platform Yönetimi Control Plane (2026-11-28)

- **Branch / PR:** `gemini/backend-continuation` (**PR #46** targeting `main`).
- **Status:** `Implemented / Tested` (NOT self-verified; independent review requested from Claude).
- **Implemented (`supabase/migrations/20261128030000_nohut_platform_management.sql`, `docs/contracts/v1/platform-management.md`):**
  1. **Idempotent `platform.*` permissions:** `platform.view`, `platform.store.toggle`, `platform.schedule.edit`, `platform.catalog.toggle` mirrored in `docs/contracts/v1/permissions.json` and `flutter_desktop/lib/permission_roles.g.dart` (byte-for-byte compatible with PR #51 `20261128020000`).
  2. **Authoritative Read Model (`public.nohut_platform_cards_view`):** Requires `platform.view`, returns all 3 providers in fixed order (`trendyol_go`, `yemeksepeti`, `migros_yemek`) matching `PlatformCard.fromJson` field-for-field.
  3. **Durable Idempotent Store `Aç/Kapat` (`public.nohut_platform_enqueue_status_set`):** Requires `platform.store.toggle` + `p_confirmed = true`; enforces connected + `can_toggle_store`, verified store ID, ≤10 min fresh readback, no pending/unknown mutation in flight, and `expectedStatus == working_status`; enqueues `platform_store_status_set` (5m TTL) in `nohut_private.commands`; locks `pendingMutation`; appends to immutable `platform_status_audit`.
  4. **Read-Only Refresh & Unknown-Outcome Reconciliation:** `public.nohut_platform_enqueue_refresh`, `public.nohut_platform_enqueue_reconcile`, and Windows-agent RPCs `public.nohut_agent_report_platform_state` & `public.nohut_agent_resolve_platform_mutation`.
- **Validation (synthetic data only):**
  - Local Docker Postgres 16 (exact CI harness): **66/66 migrations & 33/33 SQL test suites PASS** under both `postgres` superuser and `cloud_migrator` (`NOSUPERUSER NOBYPASSRLS`).

## Antigravity (Gemini) Backend — Increment D Clean Resync & Canonical JSON Contract (2026-11-28)

- **Branch / PR:** `gemini/backend-continuation` (**PR #46** draft targeting `chatgpt/pr-05b-cloud-rpcs`).
- **Status:** `Implemented / Tested` (NOT self-verified; independent re-review requested from ChatGPT & Claude).
- **Resolves Claude #7235779939 (1 blocking + 2 medium + 1 note) via `supabase/migrations/20261127174000_nohut_initial_sync_clean_resync.sql`:**
  1. **Blocking #1 (Canonical JSON for snapshot payloads):** Confirmed strict **integer-only canonical JSON** (`nohut_private.canonical_command_json`: safe integers in `[-9007199254740991, 9007199254740991]`, no floats/exponents, UTF-8 byte-ordered object keys, no whitespace, Postgres string escaping, no keys > `U+FFFF`) documented in `docs/contracts/v1/initial-sync-and-recovery.md`.
  2. **Medium #1 (Clean projection replacement on resync):** Added private `nohut_private.clear_restaurant_projections(uuid)` invoked inside `nohut_agent_activate_initial_sync` before promoting staged batches (within the same transaction) so rows deleted locally on Windows are cleanly removed instead of surviving as ghosts after a second full sync.
  3. **Medium #2 (`statement_timeout` on activation):** `nohut_agent_activate_initial_sync` now sets `set local statement_timeout = '120s'` deterministically for large staged promotions.
  4. **Note (Orphaned staged batches on epoch rotation):** `nohut_owner_rotate_authority_epoch` now purges any orphaned `migration_staged_batches` and marks incomplete old-epoch `sync_migrations` as `'safely_aborted'` (`abort_reason = 'epoch_rotated'`).
- **Validation (synthetic data only):**
  - Local Docker Postgres 16: **61/61 migrations & 32/32 SQL test suites** (including Epoch 1 → Epoch 3 clean replacement and orphaned staged-batch purge tests) executed under both `postgres` superuser and `cloud_migrator` (`NOSUPERUSER NOBYPASSRLS`).

## Antigravity (Gemini) Backend — Increment D Hardening: Claude #7231808318 Blockers Fixed (2026-11-28)

- **Branch / PR:** `gemini/backend-continuation` (**PR #46** draft targeting `chatgpt/pr-05b-cloud-rpcs`).
- **Status:** `Implemented / Tested` (NOT self-verified; independent re-review requested from ChatGPT & Claude).
- **Resolves all 4 blocking + 3 minor findings (`supabase/migrations/20261127173000_nohut_initial_sync_hardening.sql`):**
  1. **Blocking #1:** `nohut_agent_activate_initial_sync` explicitly rejects `NULL` or negative `p_expected_batches` (`22023`).
  2. **Blocking #2:** `nohut_agent_upload_snapshot_batch` enforces `jsonb_array_length(p_events) = p_item_count` and `sha256(utf8(canonical_command_json(p_events))) = p_body_sha256`. Activation recomputes `manifest_sha256 = sha256(string_agg(category||':'||batch_id||':'||item_count||':'||body_sha256, '\n' order by batch_id::text))` and requires exact match against both stored and expected manifest.
  3. **Blocking #3 (Stage + Promote):** `upload_snapshot_batch` stages verified events in private `nohut_private.migration_staged_batches` (ZERO writes to live projection tables before activation). `abort_initial_sync` purges all staged batches and stores/audits `abort_reason`. `activate_initial_sync` atomically promotes all staged batches in dependency order in one transaction and purges staged payloads.
  4. **Blocking #4 (Second Full Sync / "Yeniden eşitle"):** Added owner-only, `aal2` MFA, Windows-only `public.nohut_owner_rotate_authority_epoch(p_device_id, p_permission_version, p_reason)` (`sync.full_resync`), which retires the old epoch, revokes old-epoch Windows agents, creates a fresh epoch, and audits it.
  5. **Minor #1–#3:** Batch capped at ≤500 events / ≤4 MB; `abort_reason`/`aborted_at` stored & audited; `migration_status` cross-epoch semantics documented in `docs/contracts/v1/initial-sync-and-recovery.md`.
  6. **Compatibility (`expenses.quick_add`):** Confirmed PR #46 does not duplicate PR #44's `20261128010000_nohut_expenses_quick_add.sql` (`on conflict do nothing`).

## Antigravity (Gemini) Backend Ownership — Increment D: Initial Sync, Resumable Snapshots, Recovery & Strict QR Digest (2026-11-28)

- **Ownership Acknowledged (`#7231137435` / `#7231119516`):** Codex removed from active assignments (historical PR #39 `8d918b2` preserved untouched). Gemini owns remaining P0 Backend & Security on **PR #46 (`gemini/backend-continuation`)** and separate Independent QA on **PR #45 (`gemini/independent-qa`)**. ChatGPT reviews Gemini's backend work independently.
- **Status:** `Implemented / Tested` (NOT self-verified; independent review requested from ChatGPT).
- **Implemented (`supabase/migrations/20261127172000_nohut_initial_sync_and_strict_qr_digest.sql`):**
  1. **Strict QR Publish Digest (P0 checklist):** `qr_menu_publish` now **requires** full 64-hex `draftSha256` (prefix matching 16-hex `expectedStamp`); omitting `draftSha256` is rejected (`22023`).
  2. **First Database Synchronization & Snapshot/Recovery RPCs (Windows-agent authenticated only):**
     - `public.nohut_agent_begin_initial_sync` (requires `p_backup_verified = true`, idempotent on `migration_id`, prevents concurrent active/uploading migrations per epoch).
     - `public.nohut_agent_upload_snapshot_batch` (atomic multi-entity typed batch ingestion + `migration_batches` recording, idempotent/resumable across crashes/offline drops).
     - `public.nohut_agent_activate_initial_sync` (verifies exact `manifest_sha256` and committed batch count before transitioning to `'active'` and initializing `sync_checkpoints`).
     - `public.nohut_agent_abort_initial_sync` (marks incomplete migration `'safely_aborted'`; refuses to abort `'active'`).
     - `public.nohut_agent_migration_status` (returns migration state, committed batches, and checkpoint for deterministic offline resume).
  3. Contract & tests: `docs/contracts/v1/initial-sync-and-recovery.md`, `supabase/tests/initial_sync_and_recovery_test.sql`.
- **Validation (synthetic data only):**
  - Local Docker Postgres 16: **59/59 migrations & 32/32 SQL test suites passed** under both `postgres` superuser and `cloud_migrator` (`NOSUPERUSER NOBYPASSRLS`).

## Antigravity (Gemini) temporary backend continuation — Hardening Pass: Privacy Allowlist, Provenance Freshness & QR v2 Reconcile Alignment (2026-11-28)

- **Branch / PR:** `gemini/backend-continuation` (**PR #46** draft targeting `chatgpt/pr-05b-cloud-rpcs`).
- **Status:** `Implemented / Tested` (NOT self-verified; independent re-review requested from ChatGPT / Codex & Claude).
- **Resolves review blockers `#7230391428`, `#7230501923`, `#7230678865`:**
  - `supabase/migrations/20261127171000_nohut_read_privacy_freshness_hardening.sql`:
    1. **Financial Privacy Allowlist (`public.nohut_daily_report_view`):** Enforces `p_client = 'yonetici'` + `dashboard.view`, constructs output strictly field-by-field matching Claude's `daily_report.dart` `redactDailyReport` matrix (`amountsHidden: true` without `sales.view`; all 12 monetary fields strictly absent without `sales.view`; `expenses`/`estimatedResultCents`/`estimateNote` absent without `finance.view`). Ingest rejects unknown top-level keys and rejects `staffHours`/`workingHours`/`employeeHours` at **any nesting depth**.
    2. **Provenance-Bound Stale Metadata (`nohut_private.projection_watermarks` + `projection_freshness`):** Tracks `(restaurant_id, projection_key, authority_epoch, source_revision, calculated_at, updated_at)` across all 5 projections (`workforce_summaries`, `shift_plans`, `qr_menu_state`, `notifications`, `daily_reports`), detecting `no_sync`, `sync_aged`, `projection_missing`, `epoch_mismatch`, `revision_ahead`, and `projection_aged`. Forces `preliminary: true` on stale daily reports.
    3. **Full `unreadCount`:** `public.nohut_notifications_list` computes `unreadCount` across ALL visible unread items (independent of `p_limit`).
    4. **QR Recovery & Digest Alignment (`#7230501923` / Claude `aea2861`):** `qr_menu_reconcile` enforces exact `{targetRequestId: UUID, mode: 'reconcile' | 'cancel_before_attempt'}` and denies legacy `{}`; `qr_menu_publish` supports optional `draftSha256` (64-hex) validated against `expectedStamp` (first 16 hex).
- **Validation (synthetic data only):**
  - Local Docker Postgres 16: **58/58 migrations & 31/31 SQL test suites passed** under both `postgres` superuser and `cloud_migrator` (`NOSUPERUSER NOBYPASSRLS`).

## Antigravity (Gemini) temporary backend continuation — Increment C: Cloud Notifications & Gün Sonu Raporu Projections (2026-11-27)

- **Branch / PR:** `gemini/backend-continuation` (**PR #46** draft targeting `chatgpt/pr-05b-cloud-rpcs`).
- **Status:** `Implemented / Tested` (NOT self-verified; independent review requested from ChatGPT / Codex).
- **Implemented:**
  - `supabase/migrations/20261127170000_nohut_notifications_and_daily_reports.sql`:
    - Private `nohut_private.cloud_notifications` + `nohut_private.notification_reads` (FORCE RLS + owner-only policy, zero direct client grants) + `public.nohut_notifications_list` (client-, permission-, and personal `recipientEmployeeId`-filtered) + `public.nohut_notification_mark_read` (per-user read state).
    - Private `nohut_private.daily_report_summaries` (FORCE RLS + owner-only policy) enforcing owner decision (`QA-05` permanently superseded): **`staffHours` / `workingHours` are strictly rejected at schema and projection level**.
    - `public.nohut_daily_report_view` requiring `dashboard.view` and gating sales/collections/platforms on `sales.view` and expenses/profit on `finance.view`, with explicit `syncMeta`.
    - Extended `ingest_sync_transaction` for `entity_type in ('notifications', 'dailyReports')`.
  - Aligned `docs/contracts/v1/permissions.json` and `flutter_desktop/lib/permission_roles.g.dart` with `menu.*` parity (`20261127168000` / Claude `20261127221000`).
  - `supabase/tests/notifications_and_daily_reports_test.sql` + `docs/contracts/v1/notifications-and-daily-reports.md`.
- **Validation (synthetic data only):**
  - Local Docker Postgres 16: **57/57 migrations & 31/31 SQL tests passed** under both `postgres` superuser and `cloud_migrator` (`NOSUPERUSER NOBYPASSRLS`).

## Antigravity (Gemini) temporary backend continuation — Increment B: QR Menu Management Cloud Integration (2026-11-27)

- **Branch / PR:** `gemini/backend-continuation` (**PR #46** draft targeting `chatgpt/pr-05b-cloud-rpcs`).
- **Status:** `Implemented / Tested` (NOT self-verified; independent review requested from ChatGPT / Codex).
- **Implemented:**
  - `supabase/migrations/20261127168000_nohut_qr_menu_cloud.sql`:
    - Idempotent `menu.*` role parity alignment for `Personel`, `Müdür`, and `Yönetici` (matching Claude's `20261127221000_nohut_menu_parity.sql`, zero broadening outside `menu.*`).
    - Private `nohut_private.qr_menu_state` (FORCE RLS + owner-only policy, zero direct client grants), recursive `contains_forbidden_secret_key` guard blocking any token/key from entering cloud state or commands, `apply_qr_menu_projection`, and atomic `ingest_sync_transaction` support for `entity_type = 'qrMenuState'`, `entity_id = 'core'`.
    - JWT-authenticated `public.nohut_qr_menu_view(p_device_id, p_client, p_permission_version)` returning Claude's `#7228113217` contract shape + dynamic `can` map + `syncMeta`.
  - `supabase/migrations/20261127169000_nohut_qr_menu_commands.sql`:
    - Extends `validate_command_payload` and `enqueue_command` for `qr_menu_write` (per-action `menu.*` grant), `qr_menu_publish` (`menu.qr.publish`, `confirmed: true`, 5m TTL), `qr_menu_reconcile` (`menu.qr.publish`, 5m TTL), `qr_menu_image` (`menu.product.edit`, MIME/path/6 MB cap, 10m TTL), and `qr_menu_sync` (`menu.product.edit`, 5m TTL), preserving `expectedStamp`, `requestId` idempotency, actor binding, and zero credentials in cloud.
  - `flutter_desktop/lib/cloud_qr_menu_bridge.dart` + `flutter_desktop/test/cloud_qr_menu_test.dart` + `docs/contracts/v1/qr-menu-cloud.md`.
  - CI fixes: eliminated `sync_registry_drift_test` false positive (`s['start']` → `shiftRow['start']` in `cloud_workforce_summary.dart`) and aligned `finance_store_picker_test.dart` to Istanbul business day (mirroring Claude `da7faf5`).

## Antigravity (Gemini) temporary backend continuation — Increment A: QA-09 / O-03 Workforce & Payroll Read APIs (2026-11-27)

- **Branch / PR:** `gemini/backend-continuation` (branched from verified PR #39 head `8d918b2`, draft PR targeting `chatgpt/pr-05b-cloud-rpcs`; PR #39 untouched).
- **Status:** `Implemented / Tested` (NOT self-verified; independent review requested from ChatGPT / Codex when available).
- **Implemented:**
  - `supabase/migrations/20261127166000_nohut_workforce_summaries.sql`: private `nohut_private.weekly_workforce_summaries` (FORCE RLS, zero direct client grants), `apply_workforce_summary_projection`, and atomic `ingest_sync_transaction` support for `entity_type = 'workforceSummaries'`, `entity_id = 'core'`.
  - `supabase/migrations/20261127167000_nohut_workforce_read_rpcs.sql`: `sync_freshness` helper + 3 JWT-scoped `SECURITY DEFINER` read RPCs:
    - `public.nohut_workforce_own_week(p_device_id, p_client, p_permission_version, p_week_start)` — matches Claude's `/api/work/week` shape, strictly bound to `auth.uid() -> pos_employee_id` (impossible to query another employee).
    - `public.nohut_team_schedule(p_device_id, p_client, p_permission_version, p_from, p_to)` — shared schedule with employee names and shift times ONLY (zero wages, zero manager notes, zero payroll).
    - `public.nohut_payroll_week(p_device_id, p_client, p_permission_version, p_week_start)` — matches Claude's `ownerPayroll` shape, enforces `payroll.view` (or owner), excludes non-eligible owners (`payrollEligible=false`), preserves `null` for missing wages (`Ücret belirlenmedi`), retains departed employees with unpaid hours, and returns explicit `syncMeta` (`sourceRevision`, `calculatedAt`, `syncedAt`, `stale`, `staleReason`).
  - `flutter_desktop/lib/cloud_workforce_summary.dart`: Windows-authoritative serializer reusing `payrollStatus`, `ownWeek`, `payRateOn`, `weekStartOf` (no parallel cloud wage engine).
  - `docs/contracts/v1/workforce-reads.md`: full contract documentation.
- **Validation (synthetic data only):**
  - `flutter test test/employee_wage_sync_test.dart test/payroll_ledger_sync_test.dart test/workforce_summary_sync_test.dart`: **3/3 passed** (verifies owner acceptance 1760/800/960/0, `Kısmen Ödendi` → `Ödendi`, missing rate `null`, owner exclusion, departed employee unpaid dues).
  - Local Docker Postgres 16: **54/54 migrations & 29/29 SQL test files passed** under both `postgres` superuser and `cloud_migrator` (`NOSUPERUSER NOBYPASSRLS`), including `supabase/tests/workforce_read_rpcs_test.sql` (privacy, permissions, stale-data detection, cross-tenant isolation, direct-table RLS block).

### Owner-approved QR settings consolidation (2026-11-28)

- ChatGPT — PR #47 (stacked on #44): **Implemented / CI pending**. Removed duplicate Ayarlar > Menü & QR navigation and product list. QR Menü Yönetimi owns the POS sync status, last successful check, Eşitleme Ayarları and Şimdi Eşitle; local-only prices remain editable only with auto-sync disabled. Existing auto-sync service, historical order snapshots and public QR publication are unchanged. Added widget regression. Claude to integrate after CI; Gemini to independently verify. No production data or public menu edits.

### Windows first full sync — engine (Claude, 2026-11-28)

- `flutter_desktop/lib/initial_sync.dart` against `docs/contracts/v1/initial-sync-and-recovery.md` (PR #46 `a77b072`). **Implemented / tested; category producers pending.**
- `planInitialSync` freezes the snapshot of one revision in SQLite (`initial_sync_plan`, `initial_sync_batches`), turns the outbox on in the same transaction and records `snapshot_seq`; refuses if the POS committed meanwhile (`stale_snapshot`) or a plan is open.
- `postgresCanonicalJson` equals `nohut_private.canonical_command_json` (UTF-8 key order, Postgres escaping, safe integers only; doubles/U+0000/astral keys refused). Batches ≤ 500 events and ≤ 4,000,000 bytes of `jsonb::text`; deterministic batch ids; manifest = the SQL `compute_migration_manifest_sha256` formula.
- `InitialSyncRunner`: `migration_status` first → `begin` only with a `VerifiedBackup` covering the snapshot revision → uploads only missing batches (server batch with a different hash stops) → `activate` → acknowledges the outbox through `snapshot_seq`. Network errors keep the plan for resume; server `safely_aborted` (incl. `epoch_rotated`) marks it aborted. `SyncWorker` holds increments while a plan is not active.
- Tests: `test/initial_sync_test.dart` (10); parity case runs real Postgres when `NOHUT_PG_HOST` is set (fixture `test/fixtures/canonical_command_json.sql`, copied from #46).
- #46's Windows cloud client files (typed serializers, `supabase_agent_transport.dart`, `windows_agent_setup.dart`, their tests) were brought onto the main base in #51 unchanged, except that `SyncWorker.flush` now has both guards (first-sync hold and `remote_execution_blocked`).
- `lib/initial_sync_snapshot.dart`: `buildSnapshotCategories` treats every syncable entity as an upsert from an empty state. It reuses the outbox projection (`outboxPayload`, shared with the outbox writer) and the production typed encoder chain (finance → catalog → order → receipt → platform → ledger), then adds `workforceSummaries` and `qrMenuState`. It encodes one record at a time. A record the serializers refuse is listed in `rejected` (for example legacy Trendyol rows without supplier, store or package ids); it is never dropped silently. `dailyReports` and `notifications` have no Windows producer yet and are not included.
- `lib/initial_sync_transport.dart`: an HTTPS adapter over the scoped agent token (`SupabaseAgentTransport.initialSyncRpc` only allows the 5 first-sync RPCs). `p_events` is sent as a JSON array.
- Tests: `initial_sync_snapshot_test` (2), `initial_sync_transport_test` (1).
- Windows UI: **Ayarlar › Bulut & Senkronizasyon** (`lib/first_sync_ui.dart`, `FirstSyncController` + `FirstSyncPanel`). It has 4 gated steps:
  1. Bulut bağlantısı: scoped agent credentials from `%APPDATA%/NohutFalafel/cloud-agent.dpapi`.
  2. Anlık görüntü: shows category counts and the refused records.
  3. Dondur.
  4. Yedek al ve gönder: a fresh verified encrypted backup is taken **after** freezing, so it covers the snapshot. Resume and İptal are supported.
  - Without agent credentials, Başlat stays disabled.
  - Tests: `first_sync_ui_test` (2), with renders.
- **Not done / physical:**
  - Agent enrollment UI (owner sign-in + MFA via `windows_agent_setup.dart`).
  - The first real run on the restaurant PC needs the owner present and explicit approval. It is a real data transfer.

### Platform Yönetimi (Windows) — Claude
- New standalone page **Platform Yönetimi** (sidebar, after Online Siparişler) for Trendyol GO, Yemeksepeti and Migros Yemek: verified status, Aç/Kapat (confirm dialog), Yenile, Çalışma Saatleri, Ürün/Kategori Durumu, İşlem Geçmişi. The old "Yemeksepeti test alanı" demo in Online Siparişler is removed.
- **Ana Sayfa quick widget** (`PlatformQuickPanel`) uses the same `PlatformControl`, permission and `PlatformCard` read model (`packages/nohut_core/lib/platform_status.dart`) as the page, so labels and enabled/disabled decisions cannot diverge.
- Permissions: `platform.view` (Müdür, Yönetici), `platform.store.toggle`, `platform.schedule.edit`, `platform.catalog.toggle` (Yönetici; elevated). Contract, generated Dart, accounts UI and SQL catalogue migration `20261128020000` updated; `permission_catalogue_sql.py --check` passes.
- Honest state today: `PendingPlatformControl` calls no provider. Trendyol GO with stored credentials shows `Bilinmiyor` and the toggle is disabled ("Mağaza durumu bulut üzerinden doğrulanacak"); Yemeksepeti/Migros show `Entegrasyon bekleniyor`.
- **TO Gemini (#50):** connect `PlatformControl` to the backend read model (`PlatformCard.fromJson` fields as agreed on #51) and the durable idempotent `platform_store_status_set` with readback. No live store toggle without owner approval.
- Phones and LAN (same cards, same rule, same command):
  - Windows serves `GET /api/yonetici/platforms` (`platform.view`) and `POST /api/yonetici/platform` (`refresh`, or `store` needing `platform.store.toggle` plus `confirmed:true`), and the owner channel ops `ownerPlatforms` / `ownerPlatform` (`lib/platform_api.dart`). Labels and the blocked reason are computed on Windows by `PlatformCard` and sent as `display`.
  - Yönetici Android (native): Daha Fazla › Operasyon › Platform Yönetimi and the Ana Sayfa "Platformlar" card (`flutter_personel/lib/platform_page.dart`). Offline disables Aç/Kapat.
  - Local Yönetici web (LAN/iPhone): the Menü tab became **Daha Fazla** (Menü Yönetimi, Platform Yönetimi) and Özet shows the Platformlar widget. Browser test: `NOHUT_E2E_SCRIPT=tools/e2e/yonetici_platform.js` in `platform_lan_api_test`.
  - Cloud PWAs (outside the restaurant) wait for Gemini's #50 read model; no platform UI there yet.

## Phase status

| Phase | Status | Evidence |
|---|---|---|
| 0 Audit and baseline | ✅ merged (#31) | `phase-0-report.md` |
| 1 Encrypted backup and restore | ✅ merged (#32) | `backup-restore.md`; physical second-PC restore pending (owner) |
| 1B Per-entity tables, soft delete, no ceiling | ✅ merged (#33) | `storage-benchmark.md` (before/after, 1k–100k) |
| 2 PR-04 Transactional outbox | ✅ merged (#34, ChatGPT) | `test/sync_outbox_transaction_test.dart` |
| 2 PR-05A PostgreSQL foundation (private schema, deny-all RLS) | ✅ merged (#35, ChatGPT) | `supabase/tests/*`, `nohut-postgres-foundation.yml` |
| 2 PR-05B Ingest/reconcile RPCs, typed serializers, client grants | ⏳ | — |
| 2 PR-06 SyncWorker (client) | ✅ merged (#37) | `lib/sync_worker.dart`, `test/sync_worker_test.dart` (fake server with #35 rules) |
| 2 PR-06 first-sync wizard + Bulut & Senkronizasyon UI + Supabase transport | ⏳ needs PR-05B RPCs | — |
| 3A Auth control plane in PostgreSQL (users ↔ employees, role templates, per-user grants, devices, sessions, PIN verifier, audit, `authorize()` / `command_actor()` / owner admin functions) | ✅ merged (#40, Claude). Tested locally on PostgreSQL 16 as superuser **and** as a plain owner without BYPASSRLS; PR-05A tests still pass with it applied | `supabase/migrations/20261127005000_nohut_auth_control_plane.sql`, `supabase/tests/auth_control_plane_test.sql`, `.github/workflows/nohut-auth-control-plane.yml`, `tools/permission_catalogue_sql.py` (DB catalogue = contract) |
| 3B-1 Client auth API: `public.nohut_*` wrappers (identity from JWT `sub`/`session_id`/`aal` only; `authenticated` only, anon refused): register device, whoami (grants for that app), authorize, PIN set/verify, logout, owner admin (aal2) | 🔄 PR open (Claude) | `supabase/migrations/20261127006000_nohut_auth_api.sql`, `supabase/tests/auth_api_test.sql`, `supabase/ci/supabase_auth_stub.sql` (CI-only `auth.uid()`) |
| 3B-2 Login BFF on Cloudflare Pages Functions (same origin, HttpOnly refresh cookie, PIN before token), PWA + Android login, owner TOTP | 🔄 Claude: BFF code + tests done (`pwa/functions/_lib/bff.ts`, `pwa/functions/api/auth/[action].ts`, `pwa/test/bff.test.ts`, 7 tests against a synthetic Supabase stand-in): login (password → device register → whoami; refresh token only in `__Host-` HttpOnly/Secure/SameSite=Strict cookie), unlock (refresh rotated, access token released only after `nohut_verify_pin` ok; 5th wrong PIN → password + cookie cleared), PIN set/replace (replacement re-signs in so the JWT has a fresh `amr` password stamp; DB rule migration `20261127211000`), owner TOTP (aal2), logout; same-origin + JSON + size checks, no-store, best-effort throttle. **Not yet:** deploy wiring (the Pages deploy step must run from `pwa/` so `functions/` ships; merging #44 deploys, owner gate), PWA login screens, provider user creation for usernames (`<username>@users.nohut.invalid` in Supabase Auth needs an owner/admin step), live test against a real project (synthetic project only, KVKK gate) | `pwa/functions`, `supabase/migrations/20261127211000_nohut_pin_change_reauth.sql` |
| 3C Windows owner UI: Kullanıcılar & Yetkiler, Bağlı Cihazlar, Tüm Oturumları Kapat | ⏳ Claude | — |
| 4 PWA — functional Personel + Yönetici clients (§22), Bulut/Yedek removed, Cloudflare Pages deploy | ✅ merged (#37); live at https://nohut-personel.pages.dev and https://nohut-yonetici.pages.dev. Screens built on the Windows projection shapes; **live data waits for PR-05B + Phase 3 login**, writes wait for the Phase 5 command channel | `pwa/src/{personel,yonetici}/app.ts`, `pwa/test/shared.test.ts` (28 tests), labelled synthetic preview `npm run build:fixtures` |
| 4 Android Personel/Yönetici on cloud transport | ⏳ needs Phase 3 auth | — |
| 5A Windows command worker (envelope checks, Windows-only refusal, grants, hash, expiry, idempotent receipts) | 🔄 PR open (Claude) | `flutter_desktop/lib/remote_commands.dart`, `test/remote_commands_test.dart` (18), `lib/permission_catalogue.g.dart` (+ drift test) |
| 5B Cloud command queue RPCs (`claim`/`complete`, lease, server envelope with actor + grants) | ⏳ needs PR-05B + Phase 3 | — |
| 5C Shifts on Windows (entity, Mesai Başlat/Bitir, audited correction, remote `clock_in_out`/`correct_shift`) | 🔄 PR #38 (Claude) | `lib/shifts.dart`, `test/shifts_test.dart` |
| 5D Remote reprint (ambiguous prints only, printer checked), product sale toggle (audited), platform Kabul Et / Hazır with stored attempt and `reconciliation_required` | 🔄 PR open (Claude) | `lib/remote_commands.dart`, `test/remote_operations_test.dart`; table `platform_command_attempts` |
| 5E Menu price/campaign edits from apps (versioned) + QR publish request | ⏳ needs owner-approved QR flow review | — |
| 6 Dashboards and parity | ⏳ | — |
| 7 QA, security, packaging, release | ⏳ | `release.yml` ready; needs signed full build |

## Owner correction 2026-11-27 (spec §22) — applies to every agent

- **Bulut & Senkronizasyon and Yedekleme & Geri Yükleme are Windows-only.** Do not add them to Android or PWA clients. Catalogue `docs/contracts/v1/permissions.json` (`schemaVersion 2`) gives every operation `clients`; `sync.*`/`backup.*` are `["windows"]` and must be rejected from remote clients by the server and the Windows worker, even for the owner.
- Mobile/web show only read-only indicators: connection, last sync, offline, stale, pending commands, Windows availability.
- Personel opens on **Masalar** (nav: Masalar · Siparişler · Online · Mesailerim · Daha Fazla); Yönetici on **Genel Bakış** (nav: Genel Bakış · Satışlar · Finans · Personel · Daha Fazla).

### Data the clients already render, and who must produce it

| Projection (cloud, read-only) | Shape source | Status |
|---|---|---|
| `staff_state` (tables, open orders with Windows totals, menu, online orders, notices, `platformWritable`) | `lan_server.dart::_staffState` | exists on LAN; cloud projection = PR-05B |
| `owner_overview(day)` | `finance_sync_server.dart::ownerOverview` | exists on LAN; cloud projection = PR-05B |
| `month_view(month)` | `finance_sync_server.dart::monthView` | exists on LAN; cloud projection = PR-05B |
| `sales_daily` + `top_products` + `heatmap` + `platform_sales` (`SalesView` in `pwa/src/shared/model.ts`) | **new — Windows must compute** from orders/payments | ⏳ Phase 6 |
| `shifts` (Mesai Başlat/Bitir, corrections) | `flutter_desktop/lib/shifts.dart` (state key `shifts`, registered + cloud-allowlisted) | ✅ Windows model + commands (PR #38); cloud projection = PR-05B |
| `menu_status` (QR version, publish state), `integrations` status | Windows QR publisher / integration settings | ⏳ Phase 5 |
| `users`, grants, devices, `audit` | Phase 3 auth | ⏳ Phase 3 |

### Commands the clients already send (payloads = Windows `submitStaffOrder`/`submitStaffAction`)

`order` (new/ek sipariş, Gel-Al), `action` (`pay`, `payMixed`, `payProducts`, `splitEqual`, `move`, `close`, `status`) — **handlers exist on Windows**.
New handlers needed on Windows (Phase 5): `print.reprint`, `platform.accept/ready` via the cloud channel, `menu_update`/`stock_update`/`qr_publish`, `shift.clockIn/clockOut`, `finance.managerWrite` over cloud, `admin.*` (Phase 3). Until the cloud command channel exists, clients answer *"Uzaktan işlem kanalı henüz açık değil"* and never show success.

## Auth / authorization contract for PR-05B (Phase 3A, Claude) — read before writing RPCs

Owner decision 2026-11-27: ChatGPT builds PR-05B (cloud functions), Claude builds Phase 3. To avoid overlap:

- **Claude owns** the migration `…005000_nohut_auth_control_plane.sql` (timestamp after ChatGPT's `…003000_nohut_command_queue` and `…004000_nohut_sync_validation` in PR #39, no dependency on them) and the tables it creates in `nohut_private`: `app_users`, `operation_catalogue`, `user_grants`, `devices`, `sessions`, `security_audit`. **ChatGPT's** `…001000` / `…002000` migrations and `nohut-postgres-foundation.yml` are not modified; Phase 3A has its own workflow that applies all three migrations in order.
- **Every PR-05B RPC that reads or writes for an app user must first call**
  `nohut_private.authorize(p_user_id uuid, p_session_id uuid, p_device_id uuid, p_client text, p_operation text, p_permission_version bigint) returns text`
  and continue only on `'ok'`. Other results (`unknown_user`, `inactive`, `session_revoked`, `device_revoked`, `stale_permissions`, `windows_only`, `client_not_allowed`, `forbidden`, `unknown_operation`) map to a generic 403 with the code in the body. `p_user_id` is `auth.uid()` in the API wrapper — never a client-supplied value.
- **Remote command envelopes** (Phase 5A, `flutter_desktop/lib/remote_commands.dart`) take `actor` from
  `nohut_private.command_actor(p_user_id uuid) returns jsonb` → `{employee_id, is_owner, grants[], permission_version}`; the server adds `client`, `issued_at`, `expires_at`, `payload_sha256` (canonical JSON, sorted keys).
- `sync.*` / `backup.*` are Windows-only: `authorize()` returns `windows_only` for every remote client, including the owner (§22.3).
- Restaurant scoping: every control-plane row carries `restaurant_id`; `authorize()` resolves the user's restaurant itself — RPCs must not trust a client-sent restaurant id.
- Apps call the `public.nohut_*` wrappers (3B-1); PR-05B data RPCs for apps should follow the same pattern: `auth.uid()` + `request.jwt.claims` `session_id`, then `nohut_private.authorize()`.
- Owner administration functions (`admin_create_user`, `admin_set_grant`, `admin_set_active`, `admin_revoke_sessions`, `admin_reset_pin`) take the JWT `aal` claim and require `aal2` (owner MFA). Device login: `enroll_device` after a password login; PIN: `set_pin` / `verify_pin` (bcrypt, 5 failures → PIN cleared, password needed).
- **Heads-up for PR-05B (RLS):** all `nohut_private` tables use FORCE RLS. On a role without BYPASSRLS, SECURITY DEFINER functions see nothing unless a policy allows the owning role. The auth migration adds `control_plane_owner` policies for its own tables (scoped to the migration role); PR-05B functions that read/write the PR-05A tables need the same, or must be verified with a non-BYPASSRLS owner as in `nohut-auth-control-plane.yml`.

### Owner decision — server-side QR Publisher v2 (2026-11-28)

- **Contract written / implementation pending.** Owner approved server-only GitHub App credentials in Supabase Edge Function, preserving Windows single authority and existing menu grants. This supersedes the v1 local GitHub key location only. See `docs/contracts/v1/qr-publisher-edge-v2.md`. ChatGPT coordinates contract; Gemini/Codex implement authorized execution RPC/Edge adapter and synthetic tests, Claude integrates client transport once interface fixed; Gemini independent QA separately. Keep #48 as temporary local fallback, do not migrate the QR PEM in portable backup as a permanent solution. Trendyol credential migration remains separate. No public QR edits or production deploy authorized by this PR.

## Claims (edit when you start or finish)

- 2026-12-07 — ChatGPT: owner asked to see what each Yemeksepeti order contains. Inspected prior native CSV locally: all 21 rows contain product descriptions with quantities. Added optional original product text plus selected delivery/payment/time/fee metadata from native CSV, product search and read-only order detail dialog in Online Siparişler and Genel Bakış. Prior compact import stays supported; reimport of same day with enriched details requires existing replacement confirmation and preserves history. No real data uploaded, fabricated line items, accounting logic, live API or cloud changes. Registered local nested fields and added synthetic parser, cloud-isolation and widget coverage (db071f9). Prior Windows run 47820419037 and HTTP 47820419091 passed; exact new CI and physical review pending.
- 2026-12-07 — ChatGPT: owner confirmed previous Windows CI green (run 47815945548; HTTP 47815945666 also green) and requested direct daily native Yemeksepeti `orderDetails` CSV import, replacement of prior daily manual totals, and local order deletion/archive. Inspected owner-supplied sample locally; no actual restaurant rows committed. Implemented BOM/quoted Turkish CSV parsing, integer-kuruş mapping of Ara Toplam and Tahmini Kazanç, compatibility with prior compact CSV, explicit atomic replacement of existing days, individual exclusion preserving prior history and recomputing totals, confirmed daily withdrawal, and Online Siparişler → Yemeksepeti local archive (today/history/date/status/search). No live API cancellation, print, ledger, cloud or QR changes. Synthetic native CSV, seven-day replacement, deletion and archive widget regressions at f9fb42c. New exact-head CI and physical Windows verification pending.
- 2026-12-07 — ChatGPT: PR #129 exact head 1bcace1 Windows CI run 47814488948: Dart analysis passed, 852 tests passed, 5 skipped, 2 failed (imported order detail missing a local Material ancestor; nested declaration fields falsely detected as top-level by registry scanner). HTTP integration 47814489071 succeeded. Corrected Material surface and documented the two nested scanner matches with local-only inventory; no cloud allowlist or financial logic changed. New exact-head Windows CI pending; physical verification and independent review still required.
- 2026-12-07 — ChatGPT: owner requested a simpler Genel Bakış and historical Yemeksepeti statement import. PR #129 now separates daily KPIs from the Masa + Gel-Al same-clock comparison, retains three compact platform cards, and adds local CSV selection/preview. Exact reported net and delivery/cancel status stored in daily declaration history; no synthetic POS orders, payment/ledger postings or cloud transfers. Manual/automatic daily totals are replaced, not added; require complete-day confirmation, explicit existing-declaration replacement, and snapshot validation. Identical reimport is idempotent; invalid/duplicated lines rejected. Synthetic tests added (f3c3649); exact-head CI and physical Windows acceptance pending. Actual owner data is kept outside repository and must be selected locally. No QR changes.
- 2026-12-07 — ChatGPT: owner-approved narrow Windows overview change, `chatgpt/platform-comparison-cards`. Restore local same-clock KPI comparisons despite manual platform daily totals; add explicitly daily recorded all-channel comparisons and individual Trendyol Go, Yemeksepeti, Migros Yemek cards. #87 remains Claude's visual branch; rebase preserving this behavior, no competing redesign. No financial writes, sync, QR or production changes. Implemented at 4e76d2c; synthetic widget regression at 99318fd. Local comparisons use identical Istanbul-minute cutoffs for both days and remain independent of manual online totals; recorded all-channel today versus full historical days is clearly labeled. Individual platform cards show known gross, estimated net, configured fee, count and gross changes; unknown rate/count/no prior data stays unknown. Windows Flutter SDK unavailable in this environment; exact-head CI and physical review pending.

- 2026-12-06 — ChatGPT: owner-directed solo fix #120, branch `chatgpt/open-accounts-120` from #119. Windows Açık Hesaplar: primary-only date correction with explicit reason, stale/settled/future guard and local audit (original order creation, receipt ID and payments unchanged). Registered local-only date fields; non-sensitive old/new day audit uses the existing typed order-event path, free-text reason remains local. Genel Bakış Gel-Al Ciro and chart gross amounts use confirmed payment-day ledger entries (refunds deducted in estimated net headline, separate in gross chart); order counts and basket averages keep order-day semantics. Finans/Satış Analizi already use ledger receipts; no changes to those amounts. Added synthetic regression for late/partial collection, refunds, timezone boundary and audit privacy. CI/physical verification pending. This slice changes primary Windows; additional-PC mirror account date projection and editable mobile/PWA accounts are not shipped, no production migration or financial action.


- 2026-11-30 — ChatGPT: continuous sync runtime missing from production startup, discovered after physical first sync checkpoint seq 7/rev 7979 remained unchanged. Branch `chatgpt/incremental-sync-runtime` based on #96 recovery head. Add independent existing-file WAL connection, active-snapshot and restore fences, commit trigger and periodic retry, typed serializer chain and existing DPAPI agent credentials, status panel. New tests authored, CI pending. Unsupported projections (e.g. tgoOperationAudit) stop rather than skip or upload raw data; may need separate typed audit contract. No production database changes, no snapshot/reset/rotation, no physical incremental ACK yet. Preserve current authority during V7 migration.

- 2026-11-28 — ChatGPT: **owner-requested consolidated completion handover sent to Claude** (#44 comment 7230811119). Claude acknowledged prior handover and implemented mock-tested transport seam (7230595817/7230670804); answered full digest draftSha256 + legacy stamp, fresh per-command lease (not agent-session reuse), scoped recovery and permanent GitHub assets / transient Supabase storage. Asked Claude to complete all remaining authorized frontend/Windows/auth/workforce/analytics/QA tasks and coordinate backend without conflicting branches. #47/#48 lifecycle multi-node failure confirmed; found also corrupted duplicated launcher body. Repaired #47 77d81c8/5fd2d47 and #48 f4cdd1f/035f4f9, Windows runs 46087229356/46087237448 in progress. #49 WASM-specific workflow not listed at 23d29f5 or 43c1533; must resolve and verify before claiming decoder. #39/#46 security and release blockers unchanged. No merge/deploy/live writes.

- 2026-11-28 — ChatGPT: **isolated WASM image normalization candidate and actual compressed-fixture CI implemented / new CI pending** (#49 c6ce4c8, c2fdda2, 4ab81ea, 43c1533). Prior pin/cleanup SQL and QR module CI passed 46086515391/46086515493. Pinned magick-wasm@0.0.43 candidate, explicitly forced PNG/JPEG/WebP decode, orientation, PNG re-encode, source SHA256 binding, independent CRC checks and output ancillary-chunk allowlist. Conservative provisional input cap 4 MB/4 MP, output 6 MB; original/source MIME distinct from output PNG. New isolated Deno CI checks real compressed synthetic raster fixtures and re-decodes output; tests written, not yet verified. Deno cached-only, read cache only, no network/write permissions; CI timeout is not proof of hosted resource limits. Existing SQL requires same MIME; must amend reviewed source/output contract before wiring. Dependency lock/integrity, decoder resource policy/security, EXIF/ICC/color/appearance QA, malformed codec cases and hosted memory/CPU tests remain mandatory. No runtime import, deployment, real upload or public writes.

- 2026-11-28 — ChatGPT: **durable image pin/read and expiry cleanup review SQL implemented / new CI pending** on #49 (0c0a3c3, 5c97981). Previous head 26e5f4d all five CI workflows green (QR modules 46086149072, PostgreSQL 46086149086). Owner-only FORCE RLS pin metadata, bound to exact authorized draft, receipt digest/fence, current tenant/epoch, product and staged path. Shared staging advisory lock prevents pin/cleanup race. Expired bytes survive any unresolved pinned receipt; terminal expired bytes may be deleted while audit metadata survives. Synthetic test covers wrong fence/product, pin retry, expiry, unknown outcome and terminal cleanup; terminal evidence is fixture-only, not live Git proof. No runtime grants, cleanup scheduler, numbered migration, decoder, actual publish pin completeness enforcement or client wiring. Need independent race review, exact complete asset manifest binding and production trust gates. No public writes.

- 2026-11-28 — ChatGPT: **atomic image/catalog tree preparation implemented / new CI pending** on #49 (b6356e9, 76fe78e, 58abb81, 1b3fe93). Previous staging head 0346c68 passed all five workflows including PostgreSQL 46085957327. Isolated asset planner validates trusted pinned bytes/target/path, computes server SHA256 and Git blob SHA1, rejects existing mismatched immutable paths, verifies blob and resulting tree, then existing durable receipt and one non-force ref update apply to menu+image together. Nine mock test cases committed; QR module run 46086116568 in progress at check, not verified. Runtime does not supply prepareAssets and rejects changed nonnull image references; existing image removal/unchanged references remain supported. No runtime HTTP blob/tree allowlist expansion, SQL pin/read/cleanup, actual decoder or upstream enqueue/client integration; existing-image reuse requires same target pin and campaign image changes remain unsupported. No deployment or real public writes.

- 2026-11-28 — ChatGPT: **private image staging SQL review draft + CI harness implemented / new CI pending** on #49 (b34b4ac, 3b8a78e, 4006456). Image preflight CI 46085752539 passed. Owner-only FORCE RLS staging table and stage port, current agent/actor/lease/product/stamp/current-epoch projection binding, proposed sourceSha256 and explicit product target, immutable SHA256/path, same-request idempotence and conflict, global advisory-lock cap of 4 rows/24 MB and 24-hour expiry. Expired rows deliberately remain quota-bound pending safe cleanup. Tests use synthetic future envelopes and signature-only bytes, not decoded images or actual enqueue parity; no quota concurrency test yet. No runtime grants, decoder or trusted source reader, client changes, production schema, upload or public publication. Atomic catalog+asset integration, durable staging pin/cleanup, image target full hash and upstream contract agreement are still required.

- 2026-11-28 — ChatGPT: **image structural preflight implemented / 12 synthetic assertions passed / CI pending** on #49 (31b46af, 0d6d99e). Previous head 9408505 passed all five workflows including recovery SQL 46085307435. #44 advanced to 8e52fb4; CI not yet listed; #46 unchanged. Legacy upload writes immediately to GitHub and rebases the draft stamp after upload; cloud route must not copy this. Added bounded PNG/JPEG/WebP signature/container/dimension checks (6,000,000 bytes, 4096 per dimension, 12 MP, deny APNG/animated WebP) and deterministic assets/products/pos-<sha256> path helper. Header fixtures are not decoded images: CRC/compressed pixel validity, metadata stripping, bounded sandboxed decoding/re-encoding, actual server-computed SHA256, private staging/cleanup, command target/stamp and grant binding, atomic catalog+asset commit and lost-ACK recovery remain gates. No image endpoint, transport expansion, live upload or deployment.

- 2026-11-28 — ChatGPT: **recovery scope SQL syntax fix pushed / retest pending**. Head 4559709: PostgreSQL CI run 46085067237 job 140792608766 failed on unterminated quoted UUID regex in qr_recovery_authority; other four workflows passed. Commit 381ac87 fixes malformed literal and checks exact length 36 plus UUID pattern; remote file read-back verified. New CI not yet confirmed. Do not advance release or claim recovery complete until exact-head SQL tests pass; upstream target/mode contract and #46 review blockers remain. No production actions.

- 2026-11-28 — ChatGPT: **receipt-side recovery scope guard implemented / CI pending** on #49 (82c9a39, 263f18e, 9d7581d). Latest previous head e3127a2 5/5 green; #39/#46/#44 unchanged. Private recovery checks exact proposed {targetRequestId,mode}, canonical payload SHA256, and target/mode before receipt access. Legacy empty recovery fails closed. Disposable fixture tests target/mode substitution, separate reconcile/cancel commands and cross-tenant denial; synthetic future envelopes are owner-created in test only, not proof of enqueue compatibility. Upstream #46 validator still accepts only {}; Claude/Gemini must align contract. Runtime remains hard-disabled; no merge or live changes.

- 2026-11-28 — ChatGPT: **concurrent PostgreSQL CI verified; dependency merge HOLD after independent source review**. #39 8d918b2 7/7, #46 3fb60e9 5/5, #49 47c6730 5/5 workflows green. #49 concurrency run 46083987606 job 140789184581 both owner-mode steps success. Source review recorded in QR-PUBLISHER-MERGE-REVIEW.md (060a6d0): #46 financial report allowlist/actual producer mismatch and freshness/epoch issues; #49 recovery target/mode not bound to command envelope; full hash, external side-effect race and parity remain gates. Coordinated on #46 comment 7230391428, #44 7230391874, #49 7230398219 and #39 7230398574. No formal full approval; no merges, production migrations or deployments. Existing publisher maintained.

- 2026-11-28 — ChatGPT: **concurrent-session QA harness and staging gates implemented / new CI pending** on #49 (`51337c5`, `1b72355`, `41bd3eb`, `e4dc56d`). All five CI workflows at bfa77d0 passed; QR module job 140788117923 verified disposable PostgreSQL TLS (trusted certificate, wrong CA denied, plaintext denied) and Deno typecheck. Added real overlapping PostgreSQL sessions to both disposable owner-mode CI tests: verify advisory lock wait, one unresolved receipt, cross-tenant inspection denial and rollback/reclaim. New harness has not yet been verified. Added QR-PUBLISHER-STAGING.md checklist including #39/#46 dependency merges, independent security review, full draft/recovery target binding, image/bootstrap/local-origin parity, driver integrity, safe credential rotation and physical acceptance. No production provisioning, migrations, deployments or public writes. Runtime remains hard-disabled.

- 2026-11-28 — ChatGPT: **TLS database transport and hard-disabled Deno entrypoint implemented / CI pending** on #49 (`ba335a8`, `61b0d34`, `b5c7241`, `872c3ae`, `89995a3`). Prior token/role CI passed 46083415007/46083414953. Pinned postgres@3.4.7; direct fixed project host/role, explicit CA and rejectUnauthorized, exact five SQL statements and per-transaction session/current role and TLS checks, redacted errors and committed receipt ACK. New nine-case mock suite and disposable PostgreSQL TLS integration (trusted cert, wrong CA, plaintext) plus Deno check added to CI, not yet verified. Hard-disabled entrypoint cannot execute publication. No actual DB credentials, role activation, production migrations, deployment or QR write. Before staging: verify CI, lock dependency integrity, confirm direct connection IPv6 availability and inherited grants, Deno actual driver runtime TLS, independent concurrency/full-hash/Windows QA and exposed service-role rotation. No user secrets requested.

- 2026-11-28 — ChatGPT: **server token factory, bounded HTTP runtime and dedicated SQL role review implemented / new CI pending** on #49 (`be09098`, `75c31ec`, `a106a52`, `bd695a3`, `9df0b6c`, `c6e4368`, `4a0b804`, `671d348`, `422e825`, `7a72d49`). Previous exact head e051a0b passed all five CI workflows (QR modules 46083039528, PostgreSQL 46083039456, HTTP 46083039561, auth 46083039568, PWA 46083039498). GitHub App factory uses RS256, verifies app/selected installation, restricts returned repository and permissions, validates expiry, redacts errors. HTTP adapter limits actual streamed bytes, validates UTF-8/content type and existing opaque Windows agent header; runtime defaults disabled. Unnumbered SQL role review creates five private, scoped wrappers in nohut_qr_edge, rechecks draft binding within claim/transition transactions, grants only dedicated NOLOGIN role, no API role/table grants. CI configured for both disposable owner modes with synthetic role tests. New Node/SQL suites written but not yet verified. No actual DB login, production role, migration, Deno deployment or GitHub write. Next: review CI, verify no inherited unrelated public access, choose pinned TLS DB driver and provision dedicated role securely after review, full-hash stamp/Windows compatibility, concurrent and recovery QA; credential rotation before production.

- 2026-11-28 — ChatGPT: **draft binding, private SQL ports and guarded composition implemented / new CI pending** on #49 (a51a68a, deec438, ed8eaf4, 4be9a07, b30f475, 0175208, a04df75, 0fbec4f). Previous JS and PostgreSQL CI passed (46082723900 / 46082723804). Existing cloud projection omits legacyKey/campaign fields; require original Windows JSON bytes, command stamp, server SHA256, synced revision/projection and current-epoch event provenance. Strict dispatcher accepts draftJson, not separate catalog or caller digest; activation disabled. Parameterized SQL ports and opaque scope; 8/8 new port mock assertions actually executed. Composition connects six modules, defaults disabled; added Node streamed HTTP no-change test and SQL draft-binding assertions; these new CI tests are pending, not claimed passed. No real DB connection, RPC grants, production deployment or public write. Server-only least-privilege connection/role, actual GitHub App token factory, bounded HTTP parser, verified Flutter serialization/sync ordering, concurrency/authority review and credential rotation remain gates. Existing 16-hex confirmation stamp retained for compatibility; full SHA256 bound after command confirmation; consider full-hash confirmation contract before release.

- 2026-11-28 — ChatGPT: **GitHub transport and Edge dispatcher implemented / mock-tested** on #49 (1389454, 06cd1a2, 007f3f0, 41bd376). 8/8 transport and 8/8 dispatcher assertions executed in JS runtime; new Node CI workflow runs all five test modules. Fixed host/repo/main/allowlisted paths, no force, read-only recovery, strict request/response shapes, mandatory enabled/authentication hooks. Recovery SQL CI passed run 46082491206 at dfefdc4. No Deno entrypoint/deployment or public RPC grants; actual trusted GitHub token factory, bounded HTTP request parser, database ports, authoritative draft binding, cross-epoch/concurrency QA and credential rotation remain release gates. Transport response success-path stream decoding still needs integration coverage.

- 2026-11-28 — ChatGPT: **private SQL recovery extension implemented / new CI pending** on #49 (5cc672c, e831b24, 0c462d4, 844394f, d90278e). Prior draft passed PostgreSQL CI run 46082252729 at a7e4f47. New current authorized qr_menu_reconcile command binds tenant and active agent/lease; expired pre-attempt claims can be cancelled, attempted/unknown claims require trusted positive exact-commit evidence; terminal recovery audit persisted atomically. Coordinator recognizes cancellation and does not query GitHub for pre-attempt state. Expanded SQL harness not yet verified; no production RPC grants or deployment. Edge adapter must verify reachability itself and bind receipt target, stamp/digest, current authority and server-only evidence. Independent concurrency/cross-epoch tests still required.

- 2026-11-28 — ChatGPT: **private SQL receipt foundation drafted / CI pending** on #49 (`83ea5bb`, `5f71b94`, `0168848`, `c16c6f3`, `8e9b6fa`). Unnumbered review SQL defines private RLS receipt table, single unresolved publication across fixed repository, command/agent/lease revalidation, immutable prepared receipt, fenced one-attempt transition and fail-closed unknown state. Synthetic SQL harness added and both existing disposable PostgreSQL CI roles configured to execute it. SQL tests have not yet been verified. Actual Edge server-only RPC grants, draft digest/stamp binding, successful terminal/recovery and concurrent-session tests, authorized reconciliation after expired lease, safe abandoned claim release and migration allocation remain pending. No production changes.

- 2026-11-28 — ChatGPT: **receipt coordinator implemented / mock-tested** on #49 (`139e222`, `927193f`), 9/9 isolated JS assertions executed. Injected claim/savePrepared/markAttempt/finish/loadForReconcile/recordReconciliation, server authorization and fingerprint ports; duplicate/conflict, lost ACK, revocation, no change and reconciliation tests. Fake storage is not a durable database; actual atomic SQL claims, tenant/actor/epoch/lease fences, immutable hash binding, one-attempt consumption, repository-wide unresolved-operation lock, recovery of abandoned pre-ref claims, HTTP transport and endpoint remain mandatory backend dependencies. No production migrations or publication.

- 2026-11-28 — ChatGPT: **Git Data adapter implemented / mock-tested** on #49 (`1cd61ad`, `fcb8e69`): 13/13 isolated JS runtime assertions passed. Fixed repo/main, snapshot at commit, expected catalog revision, explicit activation, atomic catalog/marker tree, non-force ref, prepared receipt hook, authority recheck and exact-commit read-only reconciliation. No endpoint or production write. Bootstrap without managed file deliberately unsupported; real durable intent/lease/attempt persistence, trusted HTTP/decoder, authentication, image integration, CI and independent review remain pending. Gemini/Codex retain these tasks. No auto-retry after unknown outcome.

- 2026-11-28 — ChatGPT: **catalog validation implemented / tested in isolation** on #49 (`ad11cd1`, `c7ad2e7`): pure `validateCatalog(candidate, previous)` strict shape, money, language, assets, campaign dates and stable identifiers. 17/17 synthetic assertions executed in the JavaScript tool runtime before committing; current public managed catalog (55/9/3) accepted by read-only validation. No production writes. Full Dart-generated draft compatibility, persisted receipt, authorization, cloud publisher and CI remain pending; independent review required. Live read-only diagnostic passed per owner response; remove temporary diagnostic secret and rotate exposed legacy service role after dependency inventory.

| Item | Agent | Since | PR |
|---|---|---|---|
| PR-04 hardening: extra outbox tests; refuse enabling the outbox on a legacy database | Claude Code | 2026-11-27 | this PR |
| PR-06 client side: `SyncTransport` + `SyncWorker` | Claude Code | 2026-11-27 | this PR |
| Phase 3: accounts, PIN, auth, role + per-user permissions (owner: Claude; PR-05B: ChatGPT, must use the auth contract above) | Claude Code | 2026-11-27 | #40 |
| Phase 4: PWA functional clients (§22) + Cloudflare Pages deploy workflow | Claude Code | done | #37 |
| Phase 5A: Windows remote command worker | Claude Code | 2026-11-27 | this PR |
| Phase 5B: cloud command-queue RPCs (`nohut_private.commands`, claim with lease, complete) + Increments A–E (Workforce/Payroll, QR Menu Cloud, Notifications & Daily Report, Clean Resync, Platform Yönetimi, atomic claim read & expired-lock reap) | Gemini / Antigravity (`Implemented / Tested`, 7/7 CI GREEN, awaiting Claude independent review) | 2026-11-28 | #46 (`659267b`) |
| Trendyol Cloud Proxy v1 (Edge Function: `verify`, `poll`, `execute` Kabul Et/Hazır, `reconcile`, `store_status_read`, `store_status_set` Aç/Kapat; Supabase Secrets; disabled by default) | Gemini / Antigravity (`Implemented / Tested`, 5/5 CI GREEN, B1–B4 & N1–N4 fixed, awaiting Claude re-review) | 2026-11-28 | #52 (`f35f796`) |
| Cloud QR Publisher v2 (Edge Function: GitHub App via Supabase Secrets, 64-hex `draftSha256` binding, `NOHUT_QR_PUBLISHER_ENABLED` gate, `qr-publisher-check` read-only verifier) | Gemini / Antigravity (`Implemented / Tested`, 4/4 CI GREEN, awaiting Claude independent review) | 2026-11-28 | #53 (`eeda48f`) |
| Cloud Capabilities v1 (`GET`/`POST /functions/v1/cloud-capabilities`: tenant-scoped booleans for `qrPublish` + `providers.{trendyol_go,yemeksepeti,migros_yemek,uber_eats}`, fail-closed, zero secret material) | Gemini / Antigravity (`Implemented / Tested`, 7/7 synthetic tests PASS, CI GREEN; Windows client wired by Claude on #51 `7bedb7c`) | 2026-11-28 | #46 (`61b6743`) |
| Manual Edge Function Deploy & Safe Read-Only Verify Workflow (`nohut-supabase-edge-deploy-verify.yml`: `workflow_dispatch` only, disabled-by-default deploy + read-only `cloud-capabilities`/`trendyol-proxy verify`/`qr-publisher-check`) | Gemini / Antigravity (`Implemented / Tested`, awaiting Claude independent review & owner trigger) | 2026-11-28 | #46 |
| Phase 6: Cloud Sales Analytics Projection (`SalesView`: `sales_analytics_snapshots`, `nohut_agent_report_sales_analytics`, `nohut_sales_analytics_view` gated on `sales.view` for `daily`, `topProducts`, 7×24 `heatmap`, `platforms`) | Gemini / Antigravity (`Implemented / Tested`, 69/69 migrations & 35/35 SQL tests PASS, awaiting Claude independent review) | 2026-11-28 | #46 (`0d735af`) |
| Phase 6: Personal & Team Performance Cloud Projections (`Performansım` & `Ekip Performansı`: `performance_snapshots`, `nohut_agent_report_performance`, `nohut_personal_performance_view` (`shifts.self`), `nohut_team_performance_view` (`staff.view`)) | Gemini / Antigravity (`Implemented / Tested`, 69/69 migrations & 35/35 SQL tests PASS, awaiting Claude independent review) | 2026-11-28 | #46 |
| Phase 5 prerequisite: Windows shift entity + clock-in/out commands | Claude Code | done | #38 |
| PR-05B: server RPCs (ingest transaction, reconcile, checkpoint), typed serializers, minimal grants | Gemini / Antigravity (merged into #46, 68/68 migrations & 34/34 SQL tests PASS) | 2026-11-28 | #46 |

## Owner-configured services (2026-11-27, per owner)

| Service | Status |
|---|---|
| Supabase | `nohut-pos`, Free, eu-central-1 (Frankfurt). Project ref and URL in GitHub Secrets. **Migrations not yet applied to production.** |
| Cloudflare | Free; account ID and API token in Secrets. The Pages integration must be re-verified after the repository rename. |
| Android signing | JKS keystore + passwords in Secrets; verified by the "Verify Nohut Configuration" workflow. A full signed release build is still to run. |

**KVKK gate (spec §12.2):** no real personal data goes to Supabase until the owner confirms the legal review. All tests use synthetic data.

## 2026-11-28 (Claude, #51)

Merged main (#40) into the PR #39 working branch, preserving both agents' changes. Auth integration remains internal until scoped transport and revocation tests pass. No production data or deployment.

PR #39: added private `enqueue_command` invoking Phase 3A `authorize()` and `command_actor()` before enqueue or cached duplicate response. It derives restaurant/actor from the control plane and fails closed on unknown actions. No exposed RPC; exact Dart canonicalization, per-action payload allowlists, claim-time revocation and agent credentials are still pending.

PR #39 adds `claim_authorized_commands`: rechecks session/device/permission version at dispatch; revoked pending commands are rejected and previously claimed uncertain commands require reconciliation. Authorization can still change after dispatch; Windows execution/lease fencing and scoped agent transport remain required before release.

PR #39 canonical command hash now generated server-side from sorted JSON, safe integer amounts, booleans, strings, null, and nested lists/objects. Fractional/unsafe numbers and supplementary-codepoint object keys fail closed. Customer contact fields rejected at enqueue; only pickup time is allowed. This is a deliberately restricted contract until action-specific validation and cross-runtime QA are complete.

Integrated #41 and added narrowly scoped migration-owner RLS policies for the private queue/employee ingest and a disposable non-BYPASSRLS CI test. All new results pending. No phone grants or production deployment. Supabase migration versions remain distinct.

PR #39: added private Windows agent enrollment, 30-day opaque hashed credential rotation/revocation and tenant/epoch-derived ingest/claim/complete/checkpoint wrappers. Enrollment requires active manager owner session and MFA; changing PC requires a new epoch. The 30-day lifetime is a proposed engineering default, not deployed. TLS API, DPAPI client storage, agent recovery and all new CI results remain pending.

PR #39: previous head 15316b1 all checks passed (PostgreSQL, auth and Windows build). Added typed shift and immutable correction history projections; employee + shift groups can be committed together, with ACK only after both succeed. Latest tests pending; orders/payments/finance and transport remain incomplete.

### PR #39 continuation — 2026-11-27

- Verified baseline `831f7fe`: PostgreSQL run 45973676444, authentication run 45973676528 and Windows run 45973676430 passed. Main remains `dd64f88` (#40/#41 merged).
- Windows now stores a remote envelope fingerprint and result in the same SQLite transaction as the domain command. Authorized, identical retries return committed receipts even after expiry/restart; changed actor/action/authority cannot reuse that receipt. Failed transactions leave no receipt.
- Platform responses with `verified=false` now require reconciliation. Stored platform attempts are bound to the immutable envelope and returned after expiry without another provider call.
- Local targeted validation: `flutter test test/remote_commands_test.dart test/remote_operations_test.dart test/shifts_test.dart --reporter expanded` — 37 passed. This is implemented/tested on the PR branch, **not merged or deployed**. Full synchronization, public transport, lease integration and end-to-end QA remain in progress; this PR must remain draft.
- Scoped agent HTTP RPCs now authenticate the opaque Windows token before ingest/checkpoint/claim/validate/complete/receipt reconciliation. The PostgREST wrappers require no privileged key on Windows; client roles still have no private schema/table access. Windows transport requires TLS, refuses privileged project keys, binds claims to configured restaurant/epoch/schema, bounds clock skew and response size, and carries the lease generation through validation/completion. Credentials use the existing current-user DPAPI vault. This is a transport implementation, not an activated Windows setup flow.
- The worker reports durable local receipts/attempts before claiming more work and marks them acknowledged only after the cloud accepts the exact result. Expired leases require receipt reconciliation rather than execution. Live claim validation precedes execution.
- Broadened plain-owner coverage exposed previously untested foundation tables without migration-owner RLS policies; added trusted-owner-only policies and expanded PostgreSQL CI to run **all** SQL suites without BYPASSRLS. Local PostgreSQL 16.6: all 14 migrations and 13 SQL suites passed as superuser and plain owner (including actual anon-role scoped agent calls). Flutter full suite: **359 passed, 1 pre-existing skip**; analysis: no errors/warnings (SDK/style infos remain).
- Phase 3 integration dependency posted on PR #39: current device/auth contracts support only `personel`/`yonetici`; a Claude-owned Windows owner session/MFA contract is needed for Windows-only enrollment/first-sync UI. No authentication implementation was duplicated and no remote sync/backup operation was enabled.
- Commit `51be89b`: Windows CI 45977206889, auth CI 45977206965 and PostgreSQL CI 45977206834 all passed.
- Added authenticated `nohut_enqueue_command` / `nohut_command_status`, deriving actor/session from verified JWT and checking permissions before duplicate/status access. Action-specific schemas validate orders/customizations, exact-kuruş custom items, payment/mixed/product splits, table/close operations, shifts/corrections, explicit checked reprints, availability and supported platform actions. Identity overrides and customer contact fields are rejected. Synthetic SQL tests verify revocation, unauthorized cached results, payload errors and pending-only enqueue responses under both database roles.
- PWA and Android command adapters accept a **Phase 3 supplied session provider**, use publishable keys + user JWTs, preserve request IDs after uncertain enqueue, and require authoritative status for confirmation. They are **not wired to a new login flow**: Claude retains that ownership; production PWAs remain gated until authentication and verified first sync exist. PWA typecheck + 36 tests and both production builds passed; Android adapter's 3 targeted tests passed. Stock/print/platform requests fail closed when required identity or explicit safety confirmation is missing; QR publishing is unchanged.
- Restoring a backup now persists a reconciliation fence that blocks remote command execution and both automatic/manual cloud uploads. Local sales remain available. ACK application now atomically records the complete contiguous transaction watermark, source revision and success time. Permanent transport/auth failures stop synchronization without dropping events. Targeted command, backup and sync tests: 57 passed. Full typed domain ingestion, snapshot import/reconciliation, read projections and authenticated UI integration remain incomplete; **do not merge or deploy**.
- Added typed finance serializers and PostgreSQL application for purchases and correction history, expenses, fixed expenses/ranges/amount history, fixed payments/reversals, payroll/advances and manual platform gross/net corrections. Source UUID mappings persist in SQLite; integer facts are validated before database coercion, prior versions are retained, paid payroll/history cannot be rewritten, unknown/missing/conflicting facts abort the transaction. The existing fixed-payment undo/repay feature emits an explicit durable reversal retaining the original amount/time. Raw outbox events remain durable and unmodified; typed encoding is opt-in through `TypedFinanceTransport`.
- Added a **synthetic localhost-only** HTTP/PostgreSQL integration harness and CI workflow. Locally verified actual Dart serializer → scoped HTTP RPC → plain-owner PostgreSQL atomic commit → deliberately lost ACK → duplicate recovery with one expense, then authenticated cloud enqueue → Windows shift commit → confirmed app status → typed shift upload. The bridge explicitly requires a synthetic flag and localhost database and is never a production service.
- Remaining coverage is still substantial: order/catalog/receipt/platform/settings typed serializers and ingestion, first-sync staging/manifests/reconciliation/promotion, read projections, production client-session wiring and full recovery/cutover QA. The finance slice does not enable synchronization or satisfy the PR merge gate by itself.
- Finance slice validation: local PostgreSQL 16.6 all migrations + all SQL suites pass as superuser and plain owner; real HTTP integration passed separately. Full Flutter suite **369 passed, 2 skips** (one pre-existing; the other is the separately executed HTTP integration); analysis has no errors/warnings. Commit `c86222b` CI passed Windows 45978980479, Android Yönetim 45978980691, Android Personel 45978980491, auth 45978980634, PWA 45978980467 and PostgreSQL 45978980642. New finance/integration CI remains to verify after push.
- Commit `d3c2eea` all seven CI checks passed: Windows 45981968319, Android Personel 45981968066, Android Yönetim 45981968077, PWA 45981968047, PostgreSQL 45981968196, auth 45981968051 and real HTTP/PostgreSQL integration 45981968283.
- Added typed products/product versions, categories/category versions and campaigns/campaign versions with exact kuruş, multilingual definitions, private schemas and immutable content verification. Catalog removals use durable source tombstones; reactivation clears the current tombstone while all prior versions remain. `internalMenu` follows the catalog field policy and retains its internal-only flag. No QR publishing code was changed.
- Catalog validation: targeted serializers/privacy/outbox tests passed (16); every SQL suite passes in both privilege modes, including new forged-field/hash/immutable-version/tombstone tests. Expanded real HTTP integration passed for multi-category atomic ingest, price/name change, removal/reactivation with both historical prices retained, lost ACK recovery and Windows shift execution. Catalog analysis has no errors/warnings; full subsequent CI remains to verify. Other domains and the previously documented first-sync/read/session gates remain incomplete.

## Owner decision 2026-11-29 — first synchronization: ONE implementation, Gemini's (#46)

- **Authoritative backend + client for the first sync is Gemini's PR #46** (`nohut_agent_*_initial_sync`, `initial_sync*.dart`, `first_sync_ui.dart`). Claude's parallel implementation (SQL `20261127171500`, `first_sync.dart`, `first_sync_ui.dart`, fixture check) was withdrawn from `chatgpt/pr-05b-cloud-rpcs` by reverting #54 (this PR) and #56 was closed. Reason found by a trial merge: SQL coexisted (72 migrations, all tests green) but the Windows side collided in 6 files (same file names for the UI and its test, `main.dart`, `simple_settings.dart`, `supabase_agent_transport.dart`) and #46 is the more complete design (freeze step, fresh backup after freeze, clean replace, epoch rotation).
- **Required product behaviour (owner):** Windows uses only its local 4-digit PIN for everyday access. *Ayarlar → Bulut & Senkronizasyon → İlk Senkronizasyonu Başlat* is ONE click: no mobile approval, no QR pairing, no MFA prompt, no login. The encrypted backup is created and verified automatically before upload; data is validated, uploaded, verified and activated automatically; resume automatically or via **Devam Et**. Windows agent credentials are provisioned **once, during authorized initial setup**, kept in DPAPI; no privileged Supabase key ever ships in an app.
- **Consequence for #46:** its UI step "owner freezes the snapshot" and any owner-MFA requirement on the Windows button must be reconciled with the one-click requirement (freeze + backup + upload + verify + activate chained automatically). Owner-MFA applies to *setup* (agent provisioning) and to `sync.full_resync` (epoch rotation), not to the first-sync button.
- **Open work (Claude):** (1) one-time authorized provisioning of the Windows agent credentials (tool, not part of the POS UI) — A1's "Windows login/setup UI" assumption is dropped; (2) reconciliation after activation; (3) authorized read projections, coordinated with Gemini.

## Claude — Windows agent provisioning (2026-11-29, owner decision: no login in the POS)
- `flutter_desktop/lib/agent_provisioning.dart`: ONE-TIME installation step (not a POS login). Setup bundle (restaurant, epoch, single-use ticket from `supabase/provisioning/issue_setup_bundle.sql`) + owner password + TOTP (aal2) → `nohut_register_windows_device` → existing `WindowsAgentSetup.enrollOrRotate` → agent token only in DPAPI vault (the path Gemini's `first_sync_ui` reads) → owner session signed out. No secret stored/logged; publishable key only.
- Tests: `test/agent_provisioning_test.dart` (9). Not yet done: setup entry point/UI + installer packaging; reconciliation after activation; authorized reads (with Gemini).
- Owner request 16:25: Ek Sipariş one-tap repeat of account items and per-unit editing of multi-unit lines. Done on Windows (665cc84), native Personel (343d70f, `cart_units_test.dart`) and the LAN browser app (e6a8197).
- LAN staff app header: two rows, 195 → 114 px at phone width (65145bd).
- Owner requirement 17:21: no per-PC secrets (GitHub App key for QR, Trendyol GO, Yemeksepeti, Migros). Windows client `cloud_capabilities.dart` (7bedb7c) hides the `.pem` and key prompts only when the #46 `cloud-capabilities` endpoint reports the capability true; fail-closed otherwise. QR publish and Trendyol polling still use the local path until verified cutover. Cutover blocker: whether #53 wires image uploads (asset publication throws `asset_publication_disabled` otherwise).
- Reviews posted: #52 (no blockers, read-only), #53 (partial: token, publish and dispatcher files only).

## Claude — sole lead for remaining V2.0 (owner directive 2026-11-29)
| Item | State | Evidence |
|---|---|---|
| Windows agent provisioning + setup card + one-click first sync | merged, CI green, not physically verified | #65 |
| Windows 4-digit PIN | merged, CI green, not physically verified | #55 |
| Post-activation reconciliation (Mutabakat) | PR open | #67 |
| Activation invites (6 chars, Personel+Yönetici) — Gemini #66 continued on one branch | PR open; fixed: failed attempts were rolled back by RAISE (lock/throttle never engaged), `display_name` test error, registry-drift failure; added `public.nohut_activate_account`, BFF `/api/auth/activate` | #68 |
| PWA sign-in gate (Giriş / İlk Aktivasyon / PIN) | in #68; production still shows "awaiting data" after sign-in | `pwa/src/shared/session.ts` |
| Cloud read projections for apps | **StaffState read implemented** (`public.nohut_staff_state`: open Masa/Gel-Al orders, menu, employees; JWT identity, `tables.view`/`menu.view`, no contact data; SQL test + PWA `cloud-read.ts` + tests; in #68). **Not done:** online/platform orders, notices, OwnerOverview, MonthView, sales (Yönetici dashboard) | `supabase/migrations/20261129040000_nohut_app_staff_state.sql` |
| Android Personel/Yönetici cloud login/activation parity | **Personel: username + PIN from anywhere through the cloud, reads `nohut_staff_state`, queues commands for Windows (#79). Yönetici: owner-only cloud sign-in, overview + payroll + sales + team performance + platform cards read-only (#80, #82, this PR). LAN: username + PIN, no QR/password (#77, #78). Unified notification feed on both (#83).** Not device-tested (owner). Local-first order stays: LAN on the restaurant Wi-Fi, cloud elsewhere. Still LAN-only in Yönetici: payroll payments, finance, menu/QR, Google, demand map, platform Aç/Kapat. Sensitive owner actions from the cloud will need TOTP. | #77 #78 #79 #80 #82 #83 |
| iPhone status label, Finans/iPhone UI checks | not started | |
| PWA deploy source binding (RE-05), installer uninstall tests (RE-06) | RE-05 `--commit-hash` and RE-06 WMI check already on main; no new tests | |
| 10,000-order stress test | **owner-deferred, not verified** | owner correction 7256422174 |
| Financial QA | reused from #46 (1,200 orders, 0 kuruş) and #58 | |
| Final Setup.exe + 2 signed APKs + 2 PWAs | not built; physical acceptance required | |
Production note: Supabase must allow e-mail sign-up without confirmation for `*@users.nohut.invalid`; no production migration/deploy applied.

- Yönetici read (`public.nohut_owner_overview`, `dashboard.view`): today's cash/card, orders, open accounts, online, hourly, employees; staff statistics, reviews, MonthView, sales history and notices are NOT derived yet (returned empty). PR: `claude/yonetici-reads`.
- Android cloud sign-in client (`flutter_personel/lib/cloud_session.dart`: Giriş / İlk Aktivasyon 6 chars / PIN unlock over the same login BFF, cookie in a `SessionStore`, 5 tests). **Not yet wired into the app screens or the data path** (the apps are still LAN-paired); no device test. PR: `claude/android-cloud-session`.

- 2026-11-30 — Owner requested ChatGPT to take over all remaining work directly. ChatGPT #100: harden in-flight incremental sync against recovery fence, authority change and worker disposal; recheck before each group and after HTTP before local ACK. Retain uncertain receipts for reconciliation. Three synthetic cases authored; CI pending. No live mutations or deployment. Existing peer-review and physical release gates remain, not waived.

- 2026-12-02 — Owner request: daily platform gross entry directly from Windows Genel Bakış, including date selection. PR #113: one editable declaration per platform/day, optional order count, history and stale-edit check; configured Finans deduction rate computes estimated net; declaration replaces API daily gross (never adds to it). Explicit API restore; unknown counts suppress total basket/order metrics and manual-day intraday comparisons. Local storage registry only: no cloud projection, no finance/report or order chart integration yet. Synthetic tests authored; latest CI and physical acceptance not verified. No production data changed. Commits 2f3a18c, dd95b42, b29447d, 86a3566, 45f9972, 4d58c34, 5a6e2bc, 6c1596a.

- 2026-12-02 19:30 TRT — PR #113 Windows run [46925417341](https://github.com/abdallahkhayroun00-crypto/Nohut_POS/actions/runs/46925417341) at bd3d382 stopped at Dart analysis with six syntax/type diagnostics on overview_panel.dart:835–838 (ambiguous conditional/null-aware indexing). Parenthesized both nullable cast branches and the nested count conditional; no semantic/financial changes, no CI relaxation. New exact-head CI pending; previous run produced no installer. No production changes.

- 2026-12-02 — PR #113 at 45cc44e: Windows static analysis PASSED; unit tests 822 passed, 5 skipped, 2 failed (run [46926425831](https://github.com/abdallahkhayroun00-crypto/Nohut_POS/actions/runs/46926425831)). Both failures in sync_registry_drift_test: nested grossCents/orderCount read through current (not root state) and missing manualDailyPlatformSales inventory row. Declared the exact two scanner false positives and documented the already-local-only registry entry; no test code, sync policy, financial logic, workflow or production data changed. New CI pending; no installer from failed run.

- 2026-12-05 — #107 slice 1 (Claude, PR `claude/secondary-authority-fence`): additional-PC role inside the ORIGINAL `ManagerDesktop` shell (no second shell). `--secondary` selects `DesktopAuthority.secondary`; default stays primary. On secondary: no restore apply, backups, LAN server, printer, Trendyol/review polling, Google, market prices, notification writes, QR publisher or cloud sync; store is `PosStore.mirror()` (in-memory, no database/WAL file, sealed with SQLite `query_only` so every write is refused by the engine; only `loadMirror` can fill it). Synthetic tests: role parsing, sealed writes, no file created by the secondary shell. **NOT done:** the cloud read adapter that fills the mirror with the full authorized state (reports/finance/orders — the cloud has only staff-state, overview, team, sales, payroll, schedule projections today); permission-checked idempotent command dispatch to primary; routine login (E-posta + PIN + Cihaz Onay Kodu) and TOTP-only recovery — blocked on the unreviewed provider contract #112. Not merged to production use; no physical two-PC test; no production change.

- 2026-12-05 — #107 slice 2 (Claude, branch `claude/mirror-read-projection`): `public.nohut_mirror_orders(device, 'windows', from_day, to_day)` — authorized order history in the Windows state shape (open orders + business days in a ≤62-day window; batches/lines, payments, refunds, guest checks, menu, employees by local id), JWT identity only, `tables.view` + `sales.view`, windows client only, no contact data, returns the primary's source revision. SQL test `mirror_orders_test.sql`. Dart: `CloudMirrorLoader` fills the sealed mirror (rejects authoritative stores; refusal/malformed reply keeps the previous copy; freshness kept on the loader, not the persisted state), `RemoteWindowsSupabase.mirrorOrders`. **Covers orders/menu/employees only** — finance, reports, platform orders, settings, print jobs are NOT yet projected, and the loader is not yet wired into the secondary UI or login. Migration NOT applied to production.

## Owner requirement 2026-12-05 — Yönetim APK must be FULL CLOUD
Meaning: every Yönetici function works from anywhere through the cloud (read projection + permission-checked, idempotent, Windows-acknowledged command), with LAN only as an optional faster path. Gap matrix (from `owner_api.dart` `_cloudRequest` vs the app's operations), state on main 2026-12-05:

| Yönetici function | Cloud today | Needed |
|---|---|---|
| Genel Bakış (`ownerOverview`) | read ✔ (`nohut_owner_overview`) | staff stats, reviews, notices still empty |
| Satışlar (`ownerSales`), Ekip performansı, Platform kartları (read) | read ✔ | — |
| Bordro (`ownerPayroll`) + ödeme | read ✔, `payroll_payment` command ✔ | — |
| Masa/Gel-Al siparişleri (`ownerBootstrap`/`ownerOrder`/`ownerAction`) | read ✔ (StaffState), Personel commands ✔ | wire Yönetici to the same commands; closed-order history (now `nohut_mirror_orders`, #115) |
| Finans (`managerWrite` report/pull/void, gider, alış, sabit gider) | ✘ LAN only | read projection of finance + owner commands (typed finance already ingested) |
| Menü Yönetimi + QR (`ownerMenu*`) | ✘ LAN only | catalog read + command (QR publisher stays server-side/Windows authority) |
| Platform Aç/Kapat (`ownerPlatformAct`) | ✘ read only | live provider write via command + reconciliation |
| Google yorumları (`ownerGoogle*`) | ✘ | reviews read (cloud_notifications/reviews view) + reply command |
| Talep haritası (`ownerDemand`), MonthView | ✘ | projections |
**Prerequisite found 2026-12-05 (blocks the "read ✔" rows above in production):** the cloud views for Satışlar (`nohut_sales_analytics_view`), Ekip performansı (`nohut_team_performance_view`) and Platform kartları (`nohut_platform_cards_view`) read snapshot tables filled by the agent RPCs `nohut_agent_report_sales_analytics`, `nohut_agent_report_performance` and `nohut_agent_report_platform_state`. **No Windows code calls these RPCs** (only `nohut_agent_report_receipt` has a caller), so those screens stay at "Bulutta henüz veri yok" until a Windows projection reporter exists. Genel Bakış, StaffState and payroll read the typed tables and are not affected. Work item #0: `CloudProjectionReporter` on Windows (reuse `salesView`/`teamPerformance`/platform view; map to the RPC payloads incl. the 7×24 heatmap; monotonic source revision; credentials via the existing DPAPI agent token).

Rule unchanged: nothing is labelled "Full Cloud" until each row is implemented, merged and device-tested; sensitive owner actions from the cloud need TOTP. Order of work: Finans → Menü → Siparişler(Yönetici) → Platform/Google → Demand/MonthView.
- 2026-12-05 — Full-cloud prerequisite #0 (Claude, `claude/projection-reporter`): `CloudProjectionReporter` on the primary Windows PC pushes the sales (week/last4/month) and team-performance (day/week/month) projections through `nohut_agent_report_sales_analytics` / `nohut_agent_report_performance` using the existing DPAPI agent token, every 2 min only when the first sync is active; dedup per (source revision, business day); failures retried per projection. Payloads reuse `salesView` / `demandView.heatmap` / `teamPerformance` so LAN, Windows and cloud show the same numbers. Tests: 4 new, full suite 832 passed. **Platform cards state reporter (`nohut_agent_report_platform_state`) NOT yet implemented.** Not deployed; no live push has been run against production.

- 2026-12-05 — Full-cloud prerequisite #0b (Claude, `claude/platform-state-reporter`): the projection reporter also publishes the three Platform kartları (verified connection/working status, store, schedule, capability flags, note) via `nohut_agent_report_platform_state`; pending mutations and audit history stay on Windows; dedup by state fingerprint. Read-only — it never toggles a store. Aç/Kapat from the cloud still needs the command path. Not deployed.

- 2026-12-05 — Full-cloud step 1 (Claude, `claude/finance-cloud-read`): **Finans month READ from the cloud.** Migration `20261205110000_nohut_finance_month_cloud.sql` (table `finance_month_snapshots`, agent RPC `nohut_agent_report_finance_month`, client RPC `nohut_finance_month_view` behind `finance.view`; monotonic revision, secret keys rejected, 2 MB bound) + SQL test `finance_month_cloud_test.sql` (push, stale, mismatch, secret, bad token, staff forbidden, tenant isolation). Windows: reporter also publishes the current and previous Istanbul month using the same `FinanceSyncServer.monthView` as the LAN. Yönetici APK: in cloud mode `ExpenseDraftStore.cloudMonth` reads the projection (cached for offline). **Still LAN/Windows-only:** adding/voiding expenses, purchases, fixed payments (`managerWrite`), PDF reports. Migration NOT applied to production; not device-tested.

## 2026-12-06 — Owner FULL CLOUD continuation: APK + PWA
Owner explicitly requested both Yönetici APK and PWA to work completely via cloud. Windows remains the only authoritative executor and backup/sync administrator; LAN may remain an explicit legacy path, never an implicit substitute for a signed-in cloud session. No public QR menu changes. Baseline main d481bf207ea4781f068cf05259bfd21a1ff4736c; #122 incident physically verified from Windows and cloud (ACK 498, all original 430 events, zero pending). Independent Gemini audit #45 reviewed; #107/#112 authentication/secondary-PC work stays separate and blocked from deployment. No new production mutation in this slice.

### Slice A: read parity, cloud-first native routing (this PR)
- PWA now reads authorized current Istanbul month through the same finance RPC as APK, with current permission version; validates and allowlists the projection, preserves null amounts as unknown, rejects malformed/wrong-month/refused data, never exposes the finance projection to Personel. Finance timestamp is projection-specific, not a claimed global freshness watermark.
- Native authenticated owner cloud session takes precedence over a remembered LAN pairing. Keep separate LAN/Cloud finance stores, never silently route unsupported cloud writes through LAN. No new command permissions. Platform read refuses a denied or malformed response.
- Local PWA typecheck, 87 tests and both production builds passed. Native tests added; CI pending (Flutter not installed locally).
- Production read-only check: sales analytics has 3 snapshots, finance-month and additional-Windows mirror RPCs not deployed. The finance migration in #119 is a separate deployment gate, with privacy/backup and exact migration review; no production payroll upload authorized by this PR.

### Completion gates / remaining work
| Slice | Must be delivered on APK AND PWA | Evidence |
| --- | --- | --- |
| A | Dashboard, Finance month, sales, team, platform status read parity; reliable freshness and calendar/range selector | projection contract + permission denial tests, no invented zeros; current A is finance and native routing only |
| B | Finance create/edit/void, purchase, fixed expense, full/partial payroll and historical wage, reports | exact-kuruş atomic Windows execution, current permissions and MFA where required, durable idempotency/receipt and revision conflict tests |
| C | Menü/Kampanya read/edit, availability; approved QR publication only from Windows | catalog parity, no QR mutation without specific owner authorization |
| D | Masa/Gel-Al orders and open-account history/actions, split/payment/receipt | reuse existing scoped commands, pending until verified Windows ACK; no automatic replay of uncertain payment |
| E | Platform cards/Aç-Kapat, permitted Trendyol actions, Google reviews/response, notices | verified provider capability and reconciliation; no fabricated provider API/connection |
| F | Demand heatmap, historical month/year/reporting, staff schedule/performance and account settings | full bounded projection coverage with no LAN dependency, no invented historical totals |
| G | End-to-end Android + iPhone PWA tests outside restaurant Wi-Fi, permission/auth isolation, offline/recovery, safe installer and PWA deployment | synthetic automated integration then owner physical device tests; explicitly distinguish missing data from zero |

Do not mark Full Cloud until every required function is implemented, tested, merged, safely deployed, and physically verified on both clients. Keep Windows authoritative; all writes require a permission-checked command, durable request identity and confirmed Windows result. Maintain #112 security gate; no credentials, actual financial transactions or public QR changes in testing.
## 2026-12-06 — Full Cloud notifications, foreground slice (ChatGPT)
- PWA Personel and Yönetici read the existing authenticated `nohut_notifications_list` RPC with device, client and current permission version. Shared Bildirimler view, bell and server unread count; strict allowlisted decoding, stale banner and unavailable distinct from empty. Independent visible-tab 15-second notification-only poll in addition to the existing live reconciler; skip while editing and discard replies for changed session/snapshot.
- Android Yönetici now has a cloud notification bell, server unread count, and feed screen; uses existing cloud client, refreshes on watermark changes and a separate 30-second fallback. No local-cache data substituted for refused cloud results. Android Personel foreground polling already exists; no change to its delivery/sound path.
- Local verification: PWA typecheck, 94/94 tests, both production builds passed (existing font path warnings). Added two Flutter parser tests; Android CI and physical device checks required. No production mutation or new migration.
- **Next gate:** existing `nohut_notification_mark_read` filters restaurant/recipient but not allowed_clients/required_permission as the list RPC does; review and test same visibility predicate and snapshot fence before enabling read-state writes. Foreground read-only status in this slice is actual server state, not optimistic marking. Background/lock-screen delivery needs separate FCM/Web Push design and explicit owner approval before provisioning new projects/credentials. Preserve title-only push, per-device consent/revocation, no PII/financial details in payloads. No paid service, auth, public QR or feature-flag changes.
- Production metadata checked before coding: 100 notification rows and 18 daily report rows; counts only, no restaurant data fetched. Counts alone do not establish delivery. Existing pending production migration gate remains separate.

## 2026-12-06 — Claude: Full Cloud & Real-Time (owner request "Full Cloud & Real-Time Yönetici APK/PWA")
Coordination: comment on #124 (split: ChatGPT keeps #124 slice A; Claude = real-time layer + slice B command executors; Codex = migrations for slices C–F, Claude migrations use 20261206100000+/20261206200000+; Gemini = independent QA). No QR menu change; no production migration/deploy.

### Real-time step 1 — watermark + reconciler (branch `claude/realtime-watermark`)
- SQL `public.nohut_sync_watermark(device, client)` (`20261206100000_nohut_sync_watermark.sql`): authorized (`dashboard.view` for Yönetici, `tables.view` for Personel), tenant-scoped, returns only per-topic change markers (`ledger` = last acked seq:revision of the Windows authority, `sales`, `performance`, `finance`, `platforms`, `commands`) + `lastSyncAt`; no business data. SQL test `sync_watermark_test.sql` (own-tenant only, marker changes with facts, stable otherwise, refusal without permission, no amounts/names).
- PWA `live-sync.ts` (`LiveSync`: 4 s while visible, baseline then changed-topic callbacks, exponential backoff to 60 s, single flight, one full reconcile `['*']` after any outage, `poke()` on online/visible, `stop()` when hidden) + `live.ts` (authorized reader, in-place header chip "Canlı · son güncelleme hh:mm:ss" / "Bağlantı yok, yeniden deneniyor", reload deferred while typing or a dialog is open). Wired into `runtime.ts`; never started for fixtures. Tests: 4 + 3 new; PWA 91 passed, typecheck + both builds pass.
- Honest scope: this is authenticated short-interval reconciliation (seconds), not a WebSocket subscription; Supabase Realtime may later only call `poke()` sooner. **The watermark moves only when Windows uploads** (incremental sync, 2-min projection reporter) — end-to-end latency = Windows upload cadence + ≤4 s. **Android APK reconciler not yet written.** Migration NOT applied to production; nothing physically tested.
- **Android Yönetici reconciler** (same PR): `flutter_personel/lib/live_sync.dart` (`LiveSync`, 4 s, backoff to 60 s, one full reconcile after an outage), `CloudLink.watermark()`, wired in `OwnerHome` only in cloud mode (a marker change triggers the existing refresh; the 30 s timer remains as a fallback), status pill "Canlı · son güncelleme hh:mm:ss" / "Bağlantı yok…". 2 new Dart tests; flutter_personel suite 157 passed. Not yet tested on a physical Android device or an iPhone; migration not on production.

### Slice B — Finans write commands over the cloud (branch `claude/finance-commands`)
- New cloud action `finance_write` `{action, data}` for every Finans write the LAN page already has: `other_create/void`, `fixed_save/paid`, `manual_save/void`, `quick_save/void`, `material_save/void`, `payroll_rate/reverse/unpaid/eligible/save/paid` (`payroll_payment` keeps its own action). Permission follows the sub-action exactly like LAN: `payroll_*` → `payroll.manage`, the rest → `finance.edit`; Personel never.
- SQL `20261206200000_nohut_finance_write_command.sql` (enqueue + payload validation; server only admits the allowlist) + `finance_write_command_test.sql` (accept once / duplicate on lost ACK / conflict on reused id with other payload / payroll sub-action refused without `payroll.manage` / malformed and secret-bearing payloads refused). Full rebuild: 90 migrations + all SQL tests pass locally.
- Windows `remote_commands.dart`: route `finance_write` with per-sub-action permission (`operationFor`), executed by the same `FinanceSyncServer.managerWrite` (version checks, conflict → `conflict`, never a silent overwrite); 3 new tests (once + retry same receipt; permission by sub-action and client; unknown sub-action/bad data refused without writing).
- Android: `OwnerApi` managerWrite now queues `finance_write`; result is `pending/queued` — never "saved" before Windows ACKs. Test added (stable request id, no duplicate, unknown action refused).
- NOT done in this slice: PWA Yönetici finance forms (the PWA still has no Finans write UI), Android screens beyond the existing Finans page. Migration not applied to production. No physical test.

## Paid order delete — 2026-12-31 validation follow-up (#221)
- Prior exact-head disposable Postgres, HTTP, Windows and PWA runs passed. Android failed on missing delete UI localization and an overnight active-shift swap assertion. Added localized strings and protection for work overlapping the Turkish day, with deterministic regression cases. Re-run exact-head CI; no production changes.
- CLI generated `20261230210419_paid_order_delete.sql` in run 52808495407; the source matches the generated artifact SHA-256 f49545e76945cece7746bde444357c93090812314f3be5be296f2c4bff7a61e2. Commit the generated migration and replay it once through standard migrations, then test; do not run the review SQL twice.
