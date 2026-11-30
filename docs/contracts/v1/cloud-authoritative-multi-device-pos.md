# Cloud-authoritative multi-device POS — owner decision 2026-11-30

Status: approved direction; isolated table/cash executor, private session adapter, canonical read/reconciliation bridge and canonical cash/table lifecycle write candidates implemented; production cutover pending.
Supersedes the Windows-primary dependency in the previous architecture and #97
remote-client target. Does not authorize deleting or replacing production data,
rotating the current epoch, transferring real credentials through chat, changing
the public QR menu or executing real financial/platform transactions.

## Target

All installed Windows clients (1, 2, 3, etc.), Android Yönetici, Android
Personel and iPhone PWAs use one authoritative cloud transaction service.
There is no designated primary Windows PC in the online path. The same business
operation has the same rules and results on every permitted client, subject to
role/grant and physical hardware constraints. No LAN or mandatory VPN.
Dashboard first; username/email + trusted five-digit PIN; secure new-device proof;
owner MFA and server-enforced permission checks and revocation. Windows-only
backup/sync administration is retained, not exposed to mobile users.

## Responsibility

- Cloud PostgreSQL: canonical business records and accounting, atomic transaction
  execution, tenant/actor/permission enforcement, invariant validation, immutable
  event/audit history, operation version and durable request idempotency.
- Server worker/Edge: provider credentials, Trendyol reads and writes, durable
  pre-attempt receipts and single execution fence; unknown outcomes reconcile by
  read, never blind retry. QR publishing remains separately gated; no public
  menu change. Yemeksepeti/Migros/Google depend on actual provider access.
- Every client: authorized reads, subscriptions/freshness, encrypted local
  cache and outbox, same operation request/receipt protocol. No privileged
  Windows agent key shared with arbitrary clients. No direct public table writes.
- Local hardware: print and terminal operation requires reachable, authorized
  device. Route to a registered printer agent, show queued/unavailable if offline;
  one durable job/receipt, never claim a print or payment succeeded without proof.

## Online transaction contract

Each operation includes a stable request UUID, expected entity version(s),
operation type and validated payload. Actor/tenant/grants from verified server
session, not caller values. Transaction locks affected aggregates in consistent
order, validates money in integer kurus and business day in Europe/Istanbul,
persists effect and idempotency receipt atomically. An identical retry returns
the original result; changed payload for the same ID is a conflict. Stale edits
must reload, never last-write-wins for money or table state. No success until
committed; pending/unknown/reconciliation required are explicit.
Platform actions require a separate durable one-attempt fence before outbound
PUT plus provider readback; SQL transactions cannot make an external API atomic.

## Offline semantics

Cloud reachable: any authorized device can operate even if all other PCs are off.
Cloud unreachable: local cache marked stale; draft orders and explicitly supported
offline actions go into durable encrypted outbox. Physical cash received is a
local observed fact, not a fabricated cloud receipt. Do not approve card payments
without terminal evidence, double-spend balances, overwrite paid orders or
silently merge competing financial records. Conflicting operations enter
reconciliation with immutable evidence and audit. Full unrestricted concurrent
offline finalization on disconnected devices is not promised; any emergency
offline till policy requires a separately reviewed allocation/fencing design.

## Transition gates

1. Keep current Windows-first production path intact. Inventory actual Windows
   domain operations, schema/projection gaps, provider state, auth and existing
   command receipts; identify canonical versus derived data.
2. Build isolated synthetic cloud transaction executor starting with order/table
   lifecycle and payments; port existing business invariants, idempotency and
   authorization tests. Do not enable in production by default.
3. Port workforce (manual Vardiya/Mesai, no approval, wage history, partial and
   full payroll, Nakit/Havale/Karma), menu/catalogue, analytics, reports,
   notifications and other authorized workflows; preserve existing IDs/history.
4. Move provider execution to server-only credentials after verification-only,
   one-attempt fencing, reconciliation and exclusive poll cutover. No real
   credential transfer until approved secure mechanism available.
5. Connect all clients to new versioned API; retain Windows encrypted cache,
   backup/recovery, local peripheral support; verify role parity.
6. Reconcile complete migration from authoritative SQLite plus cloud projections,
   including unprojected records. Compare row counts and financial totals,
   immutable IDs and historical wage/ledger/receipt fidelity. Back up, verify
   recovery, drain old authority and outstanding commands, then fenced cutover
   with rollback plan that never resurrects stale writes. Do not switch live
   authority without verified migration and explicit go-live.
7. Physical acceptance: Windows 1 off, Windows 2 in another network/country
   and Windows 3, Android Yönetici/Personel and iPhone perform authorized online
   operations; all PCs off still permits cloud-only phone operations. Test
   overlapping edits, duplicate requests, lost ACK, provider ambiguity, revocation,
   cloud outage/reconnect, device loss/replacement, restore, and unavailable
   physical printer/terminal. Synthetic writes before any authorized live tests.

## Existing work

#97 login UI, native owner adapter and command transport are reusable; legacy
queue execution by Windows is not the new target. #98 verification-only proxy
and no-fallback guards are reusable; do not enable provider mutations before
durable cloud execution and single-authority cutover. #96 successful first sync
is migration evidence, not proof of complete canonical cloud migration.
No production changes in this contract PR.

## First implementation increment
`supabase/review/cloud-v7/table-cash-executor.sql` is review-only SQL, not a migration or a public API. It implements a server-side table order open (one catalog item per request), add line, move table, partial/full cash record, and close only at zero due. Prices are read from a synthetic catalog; integer kurus; per-tenant lock and unique open-table constraint; Istanbul daily sequence; current permission lookup, optimistic version, atomic cash row and immutable request receipt (identical retries return original result; changed actor/payload refused). No Windows process participates. The private invoker function receives trusted actor inputs from a future verified session adapter; no public/anon/authenticated access. Synthetic tests cover denied grants, cross-tenant access, stale writes, overpayment, occupied table, exact retries and two simultaneous DB sessions. CI workflow `nohut-cloud-v7-review.yml` is disposable PostgreSQL 16; results must be verified before claiming success.

This is deliberately a small reference slice, NOT existing production schema integration. Coarse tenant serialization is a conservative initial choice; it needs load tests. Catalog modifiers, discounts, mixed/card/guest payments, pickup, refunds, terminal evidence, full business rules, authenticated RPC integration, append-only enforcement for privileged writers, migration/import, offline sync and physical UI still need work. No production schema changes, secrets, transactions or data transfer. Existing Windows production remains unchanged.

## Second increment: authenticated execution boundary (2026-11-30)
The first executor passed PostgreSQL concurrency and lost-ACK CI (run 46447128694). `session-adapter.sql` now bridges the experimental executor to existing `auth.uid()`, registered devices, application and provider sessions, live `nohut_private.authorize` and `effective_grants`. Actor, tenant, client and grants are derived on the server. The adapter requires active account/device, existing provider session, owner aal2, current permission version, a private time-limited trusted unlock proof, and enabled tenant cutover generation. By default no tenant is enabled. Functions remain private invoker functions; no runtime role or client endpoint is granted. Only disposable test fixtures issue unlock proofs; a secure issuance/revocation/device-approval flow, rate limiting, provider/session security review and production ACL design remain necessary. Tests exercise default-disabled cutover, missing proof, MFA, device mismatch, missing payment grant, shared read across clients, stale permissions/generation and revoked provider session. New exact-head CI pending; no live calls or migrations.

### Existing projection inventory (read-only live schema inspection)
- `nohut_private.orders`: restaurant + persistent UUID, legacy local ID, channel/table, business day/daily number, totals/paid/due, service/close/cancel state, entity_version and source_revision. Map full status lifecycle, not just reference closed boolean.
- `pos_tables`: UUID/label and revision; validate table mapping, not just five hard-coded numbers.
- `products` / `product_versions`: current version pointer and price_kurus, active/available/internal flags. Preserve historical sold version, modifiers/campaigns/custom lines. Never trust client price.
- `payments`: persistent payment UUID, actor, method, received/change, net/reversal, guest allocation, combined-payment/terminal references and revision. Reference cash row alone is insufficient for complete migration.
- `app_users`, `devices`, `sessions`, provider `auth.sessions`: existing identity/control plane reusable; strict PIN unlock proof/issuance still needs implementation. No primary-agent secrets in clients.
- `sync_checkpoints`: V6 ingestion authority stays active; new V7 tables must not be written by legacy projection ingestion or dual authority. Before cutover reconcile every canonical fact and audit, not just totals.

PR #100 continuous synchronization physically verified: seq 7→24, revision 7979→8142, 14 committed transactions/17 events, 0 pending at 18:43 TRT. Preserve this production path; no reset or first-sync replay. V7 review is deliberately separate; the adapter uses existing auth schema but experimental order tables, not production canonical writes.

## Third increment: existing commercial schema read bridge (2026-11-30)
`canonical-read-bridge.sql` uses current `nohut_private.pos_tables`, `orders`, `products`, and `product_versions` through the existing V7 private session context. It returns stable existing UUIDs, entity versions, active table orders and current active catalog pricing without copying or replacing IDs. Restaurant, client and permissions are derived from the verified session. No runtime grants or public RPC exist yet.

The private `canonical_inventory` compares 20 fixed order/catalog/payment/cash tables using row counts and sorted SHA-256 fingerprints of complete PostgreSQL JSONB rows, including historical/soft-deleted facts. It also computes local order totals and reports balance/payment-net mismatches, duplicate occupied tables, missing table references and missing current product versions. Fingerprints are PostgreSQL-version/serialization dependent (including session timezone for timestamp conversion); compare only under matching settings and consistent database snapshots. This is a limited baseline, not a full migration manifest: staff/payroll, provider versions, receipt and QR history, and unsynchronized SQLite data still require reconciliation. Large data sets require bounded/streamed hashing before use. It deliberately always reports cutover_ready=false. No inventory data copied out of production.

Synthetic tests against the full existing migration stack check tenant isolation, canonical IDs and balance, stable inventory and a changed payment net/fingerprint. The write path still targets the isolated reference executor; actual canonical payment/order write logic, actor-to-employee mapping, cutover fencing against old writers, card/split/refund and print/ledger parity remain blockers. No live writes or authority rotation. Preserve #100 continuous synchronization.

## Fourth increment: canonical cash write candidate (2026-11-30)
The previous exact-head V7 CI passed all five workflows (46459361574 for review executor). `canonical-cash-write.sql` now implements partial/full cash recording against the existing order, payment and order-event tables under a private authenticated session. It preserves existing order/payment IDs, resolves the active linked employee via employee_source_ids, validates current balance against net payments, records cash/change in integer kurus, increments order version/revision, and commits payment, audit, request receipt and revision together. A repeated identical request returns its stored result; changed request or stale version is refused.

Separate private write gate defaults disabled; a generation check and locks on restaurant/authority rows reject execution if any legacy authority epoch remains active. This is an interlock, NOT a complete mutual-exclusion/cutover protocol: legacy provisioning/recovery must also be fenced permanently before enabling V7. No actual epoch was retired. The synthetic test retires its own fixture epoch inside a rollback. No public endpoint or runtime privileges.

Conservative scope decision: only ordinary open local orders. Guest checks, combined payments, any terminal-attempt history and open cash sessions are refused until corresponding accounting workflows are ported. No real charge, receipt print, cash-session/terminal integration, payment refund, order close/create/move or analytics update implemented by this increment. Source revision counter is seeded explicitly by synthetic fixtures; a complete verified migration baseline and cross-table version policy remain required. Synthetic tests cover disabled gate, active legacy authority, missing actor mapping, overpayment, insufficient received cash, partial/full payment, replay, stale edit, actor/audit/ledger reconciliation. Canonical concurrency and rollback/recovery tests still required. Previous reference-engine concurrency tests are not proof of canonical race safety. No live changes or data transfer. Keep #100 working.

## Fifth increment: canonical table lifecycle (2026-11-30)
`canonical-order-write.sql` adds open table, add catalog line (new batch), move to an unoccupied table and close fully paid table against existing orders/items/batches/events and product versions. Uses the same private write gate, tenant lock, generation, revision and receipt namespace as canonical cash. Checks active mapped employee, permission, current entity version and current available catalog version; rejects caller-supplied price, occupied tables, stale edits, mismatched line/payment totals and unpaid close. Request replay returns the original result without inserting another order or batch. Tests exercise an end-to-end synthetic order, add, move, cash payment and close; prior cash test passed at run 46460637755. New lifecycle CI pending.

Scope decisions: one catalog line per request; restrict to current five table labels and ordinary table orders, reject guest/combined/terminal contexts; no custom lines, modifiers, campaigns, Gel-Al, cancellation/refund, printing or service state editing yet. The provisional numeric ID allocator must be seeded from full SQLite nextId and daily numbering history before cutover; current projection max alone is insufficient. Full cross-device canonical concurrency, print queue integration, secure enrollment, permanent legacy writer fence and canonical production migration remain blockers. Private review-only code, no runtime grant or live changes. Existing V6 sync stays active.

## Sixth increment: card evidence, mixed and guest payments (2026-11-30)
Previous canonical table lifecycle exact-head CI passed 5/5 (46461434888). The new private canonical_split_session candidate records cash and previously verified card evidence atomically, including a mixed payment in a single request, with existing employee mapping, version/generation checks and receipt namespace. Private evidence is bound to order, expected version, generation, guest and amount, single-consumption and transaction reference. Cash and order mutation candidates reject while unconsumed evidence exists. This is a recording path only: no terminal dispatch, payment processor call, trusted evidence issuer or new terminal authorization is implemented. Synthetic fixtures create evidence directly; no runtime privileges. A real issuer must validate merchant/device identity, provider confirmation, uniqueness, currency and amount, and use shared durable reservation/fencing before dispatch with ambiguous-result reconciliation; it must not trust client assertions. No card charge occurred.

Guest payment scope: pre-existing fully allocated checks only; validate direct paid amounts and allocations against order totals, reject missing guest, overpayment and unmatched historical allocation records; update guest/order balances, cash/card rows and receipt atomically. Guest-check creation/editing, closing guest orders, receipt printing, multiple-order combined payments, legacy terminal contexts, open cash sessions and refunds remain blocked or unimplemented. No full card/guest parity claim. No production schema or authority changes. New synthetic tests authored; exact-head CI verification pending.

## Owner correction — manual Kart (2026-11-30)
Supersedes the terminal-evidence requirement in increment six. The owner explicitly wants the existing Windows manual Kart workflow, not bank integration now. canonical_split_session accepts manual Kart, Karma and guest records without terminal evidence. The operator records an externally completed payment, not a bank authorization. Result card_mode=manual, bank_authorization=false; no invented transaction_id or terminal_reference. Unresolved terminal/evidence contexts remain blocked. Future bank integration is deferred, not a V7 prerequisite. No production changes.

## Seventh increment: Trendyol durable cloud command queue (2026-11-30)
Manual Kart correction passed V7 review CI at 46463264270. For Trendyol, review-only trendyol-job.sql adds a private tenant/provider/generation gate, known package and supplier/store binding, existing online.act permission, authenticated enqueue and a five-minute queue expiry. A durable dispatch permit is issued once per package/action only after a server worker's trusted read of the appropriate provider status. The caller must commit the permit before PUT; retries cannot receive the permit again. A lost permit or ambiguous PUT remains dispatched/unknown; only readback may confirm it. Existing provider status may resolve no_change without PUT. Queueing and dispatch remain distinct from confirmation. Synthetic tests cover disabled gate, active legacy authority, unknown packages, duplicate request/action, single dispatch, ambiguous outcome and readback. No live network calls, credentials, runtime grants or authority retirement. The conservative one-action lifetime uniqueness blocks retry even after expiry/denial until a separately reviewed reconciliation/reissue flow exists.

Remaining: dedicated least-privilege worker with durable scheduling/polling, validated store/package readback and HTTP integration, persistent status/line projection import, explicit provider-exclusive cutover and permanently fenced legacy writers, owner MFA/session revocation race review, true concurrent worker tests, bounded durable rate limits and recovery of unknown jobs. The existing #98 proxy remains verification-only; do not enable full mode. No real Trendyol order or store status was changed. Bank integration remains deferred per owner correction.

## Owner correction — Trendyol API configuration sharing only (2026-11-30)
This supersedes the proposed cloud polling/dispatch worker in increment seven. The owner requested ONLY saving the existing Trendyol API configuration so the other authorized Windows installations can use the same integration without manual re-entry. Keep existing Windows-triggered polling and actions; do not introduce autonomous cloud order intake, scheduled cloud polling, or an independent cloud command worker. The review-only queue remains disabled and is deferred, not a V7 delivery requirement. No change to existing restaurant Trendyol behavior.

Security design choice (pending implementation): prefer an on-demand server-side credential proxy, with the owner configuring credentials once in protected server storage and Windows 1/2/3 using authenticated, permission-checked calls. Do not synchronize plaintext credentials through ordinary POS records, backups, PWA/Android, logs, or client configuration downloads. The existing #98 verification-only proxy cannot yet serve this purpose end to end. If a Windows-local credential path is needed instead, require an explicitly reviewed encrypted owner-authorized provisioning design with trusted-device binding and revocation. Do not copy existing production credentials automatically. Prevent simultaneous duplicate Windows polling/action side effects using an exclusive lease and shared request fencing; no new autonomous polling. If every Windows device is off, no new Trendyol polling occurs under this requirement. Other V7 POS cloud functions remain independent of Windows. No production changes.
