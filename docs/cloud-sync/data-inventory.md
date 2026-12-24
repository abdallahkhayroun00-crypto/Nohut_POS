# Nohut POS — Persisted Data Inventory (Phase 0, PR-01)

Spec: NOHUT POS 2.0 Master Specification V5.1, §4.1, §18.2 and §19.9.
This file was produced by reading the source. It describes what the code stores today. Nothing has been migrated, uploaded or deleted.

| Item | Value |
|---|---|
| Baseline `main` at start of Phase 0 | `cbbb130defdc7df73c9cb61331b4ab42571ba887` (PR #27 merged) |
| Branch | `claude/inspiring-mccarthy-t5ywuv` (after PR #30) |
| Machine-readable contract | `flutter_desktop/lib/sync_registry.dart` |
| CI guard | `flutter_desktop/test/sync_registry_drift_test.dart` |
| Method | `grep`/regex over `flutter_desktop/lib/*.dart` for every receiver that holds the whole state (`s`, `state`, `data`, `next`, `db`, `migrated`, `current`, `updated`, `finished`, `widget.state`, `.data`), plus a line-by-line reading of `pos_store.dart`, `pos_logic.dart`, `operations.dart`, `staff_commands.dart`, `mobile_pairing.dart`, `windows_vault.dart`, `partner_credentials.dart`, `receipt_printer.dart`, `lan_server.dart`, `customer_accounts.dart`, `trendyol_go_readonly.dart`, `finance_logic.dart` and `platform_workflows.dart`. |

Status legend:
- `VERIFIED_EXISTING`: present on `main`.
- `IN_FLIGHT_PR`: only on an open PR.
- `PROPOSED_V5`: does not exist yet.

Classes: `PUBLIC`, `INTERNAL`, `PERSONAL_PII`, `FINANCIAL`, `SECRET`, `DEVICE_LOCAL`, `DERIVED`, `TRANSIENT_API`, `NOT_COLLECTED`.

### PR #39 additions (in flight, 2026-11-27)

`cashBook.movements[].syncId` is additive persistent identity metadata; the movement subtree is now declared/allowlisted field by field rather than opaque. Typed cash sessions retain opening/closing actors/times and exact captured opening/count/expected/variance values; movements retain signed kuruş, source time and reason. Closed sessions and movements cannot be rewritten or silently omitted. Windows remains the source of the expected-cash calculation.

`terminalAttempts[].syncHistory[]{id,ordinal,observedAt,origin,status,dispatched,transactionId,amountCents,orderId}` records every newly observed state change atomically at the SQLite commit boundary, including before cloud is configured. It never calls a gateway. Existing historical states without prior observations are explicitly `legacy_current`; no earlier times/states are invented. Archived attempts are flattened into the same private projection without deleting them or replaying them elsewhere. Cloud terminal approval requires exactly one matching synchronized card payment; source amount/order/reference and confirmed history are immutable. No PAN/CVV, SDK response payload or processor/device configuration is uploaded.

Combined payment groups preserve the stable source reference, exact cash/card/received amounts, capture time and ordered membership. They link to the original tagged order payments through deferred tenant-scoped FKs, retaining allocations and refunds in their original order history; `accountKey` stays local. Private FORCE-RLS tables are `combined_payment_groups`, `combined_payment_members`, `terminal_attempts`, `terminal_attempt_events`, `cash_sessions` and `cash_movements`; clients have no direct grants.

Normalized Trendyol packages now add `totalKnown` and `lineFacts[]{name,qty,unitPriceCents,options,removed,extras,originalQty,quantityKnown,unitPriceKnown,itemIds,cancelledItemIds}`. This commercial-only collection also retains fully cancelled lines; the original active `lines` is unchanged. It stores no raw API object or contact field. Source quantity/price knowledge is explicit; legacy missing provenance is not invented.

Typed platform storage uses the stable supplier/store/package identity, a separate current record and immutable commercial versions/line facts. Version IDs compare complete canonical content, rather than relying on a hash alone; duplicate identical lines receive distinct stable IDs within the immutable version. Missing legacy external line identity is never inferred from catalog names or mutable list positions. Prior commercial versions survive corrections and state changes. Current source order total is distinct from unknown gross/commission/discount/bank-settlement values. Preparation notes remove known source contact values before outbox persistence; platform contact fields and raw payloads stay local. Direct client table access remains denied. Review retrieval/storage/notification contracts remain Claude-owned and are not covered by this serializer.

`agent_enrollment_requests` is a private FORCE-RLS server ledger of request ID, verified owner/device/authority, token SHA-256 and resulting agent ID. It supports idempotent enrollment/rotation without storing plaintext tokens. Current-user DPAPI holds the active scoped agent and any pending setup request locally; no user refresh token is stored in this vault. Pending setup is not active credentials. The empty `.lock` sidecar only serializes setup across Windows processes. These credentials/sidecars are excluded from business projection and require reauthorization after restore.

`printJobs` additionally persists `syncId`, `syncReceipt{schemaVersion,sourceFormat,body,privacy}` and `syncPrintHistory[]{id,ordinal,observedAt,origin,state,attempts,spooledAt}`. These are local audit metadata even when cloud recording is disabled. The original snapshot, printer text, state and dispatch behavior are preserved. Cloud serialization uses only the redacted frozen copy, validates its hash and complete event chain, and never sends printer bindings, native error strings or the original `text`/`snapshot`. Prior unobserved states are labelled `legacy_current`; missing historical kitchen snapshots cannot be fabricated. Archived jobs stay linked to the retained deleted order and are never erased or replayed by the cloud. Private `receipt_snapshots`, `print_jobs` and `print_job_events` retain immutable content/events and typed current status with FORCE RLS and no direct client grants.

Local orders now persist additive UUIDs for lines, payments, refunds, guests, allocations, audit events, line edits and voids in the same SQLite transaction as their changes. Batch and order source IDs map through `cloud_source_ids`. Original quantities and historical line-edit snapshots remain intact; reordering never assigns a new line identity. Explicit first-sync preparation backfills metadata before snapshot capture. These fields do not change commercial amounts or printing.

The typed local-order projection includes Windows-calculated integer-kuruş totals, pseudonymous customer links/pickup time, historical sale definitions (never inferred catalog links), customizations/campaign components, split-check allocations, refunds and complete audited deletion. Cloud `order_events`, `order_line_edits`, `order_voids`, `guest_checks`, `guest_allocations`, `payment_guest_allocations` and `deleted_order_audit` are private FORCE-RLS tables. Financial omissions, altered immutable facts, mismatched manifests and archive-free deletions fail before ACK. Removed nonfinancial guest allocations retain tombstones and prior ledger versions. Customer name/phone and raw platform payloads stay local; existing audit-link text is scrubbed before outbox persistence. Platform orders deliberately remain unsupported until their dedicated projection is complete. Receipt/print synchronization and all other pending domains remain required; this local-order slice is not full sync.

| Persisted table | Purpose and classification | Cloud policy |
|---|---|---|
| `remote_command_receipts` | Immutable envelope SHA-256 + committed result, written in the domain SQLite transaction (`INTERNAL`, `FINANCIAL`) | Scoped agent reports exact outcome; no raw credential or customer payload |
| `remote_command_report_acks` | Durable acknowledgement of each receipt fingerprint (`INTERNAL`) | Local bookkeeping only |
| `cloud_source_ids` | Stable source kind/key → UUID allocated once; included in SQLite backups (`INTERNAL`) | IDs referenced by typed rows; never derive them from list positions or display labels |
| `finance_sync_reversals` | Original fixed-payment month, template, amount and payment time plus explicit reversal time (`FINANCIAL`) | Typed reversal retains undo/repay history; captured atomically with the local mutation/outbox |
| `catalog_sync_removals` | Source catalog key, last allowlisted product/category/campaign definition and removal time (`PUBLIC`, `INTERNAL`) | Explicit tombstones; commercial versions are retained when a product disappears or returns |
| PostgreSQL `typed_record_versions`, `typed_record_history` | Typed current finance facts and immutable prior versions (`FINANCIAL`, payroll `PERSONAL_PII`) | Private FORCE RLS; trusted migration owner only, no direct client grants |

Finance's nested allowlist now explicitly covers purchases, quantity/price/discount and quick-receipt arrays, all existing purchase corrections, fixed-expense active/amount histories, payments/reversals, payroll/advances, expenses and manual platform gross/net history. Detailed-purchase history fields `previousDiscountCents`, `previousUnitPriceCents`, `previousQuantityMilli`, `referencePriceCents` and manual-platform history fields were verified against the actual writers and declared in the runtime registry. Undeclared nested fields remain excluded.

Published `localMenu`, `qrCategories` and `qrCampaigns` now use typed versioned projections. `internalMenu` has the same declared product fields (`normalizeFieldPath` maps its schema to `localMenu`) and a distinct identity namespace/internal-only flag. Campaign component translations are validated field by field in the immutable version. Unpublished QR drafts, publisher bookkeeping, credentials and device settings remain local. The QR publishing flow itself is unchanged.

---

## 1. SQLite database `nohut-pos.sqlite3`

The database lives at `%APPDATA%\NohutFalafel\nohut-pos.sqlite3` and can be overridden with `NOHUT_POS_DATABASE`. Pragmas: `journal_mode=WAL`, `busy_timeout=15000`, `synchronous=FULL`.

| Table | Key | Content | Class | Sync policy (proposed) | Status |
|---|---|---|---|---|---|
| `state_snapshot` | `id=1` (single row) | `revision` INTEGER (fences every write), `payload` TEXT, `updated_at`. **Since Phase 1B the payload holds only the small core** (settings, menu, finance, …); the growing collections live in the `pos_*` tables below. | all classes of §2 | Never uploaded as a blob. It is projected per entity through the registry (spec §2.2). | VERIFIED_EXISTING |
| `command_receipts` | `request_id` | Idempotency receipt: the full request `payload` JSON and the `result` JSON. Written by `PosStore.command` (staff phone orders/actions, finance sync). | INTERNAL, **PERSONAL_PII** (a Gel-Al phone order payload contains `customer.phone`) | Keep request identity, hash and outcome. Cloud copy redacted (spec §19.6.5). | VERIFIED_EXISTING |
| `deleted_requests` | `request_id` | Opaque IDs of commands that belonged to an order removed by `deleteOrder`. | INTERNAL | Anti-replay identity; must survive restore. | VERIFIED_EXISTING |
| `pos_meta` | `key` | `storage_version` (2), `migrated_at`, `present:<stateKey>` markers | INTERNAL | Local | VERIFIED_EXISTING (Phase 1B) |
| `pos_orders` | `row_key` = order id | One row per order: `seq`, `json` (the full order aggregate), `source`, `created_at`, `closed` | FINANCIAL, PERSONAL_PII | `orders` + children | VERIFIED_EXISTING (Phase 1B) |
| `pos_print_jobs` | `orderId:batchId:kind` | One row per print job: `seq`, `json`, `order_id`, `state` | INTERNAL, PERSONAL_PII (name + time only) | `receipt_snapshots`, `print_jobs` | VERIFIED_EXISTING (Phase 1B) |
| `pos_platform_orders` | supplier:store:packageId | One row per Trendyol Go package: `seq`, `json`, `status`, `created_at` | FINANCIAL, TRANSIENT_API | `platform_order_records` | VERIFIED_EXISTING (Phase 1B) |
| `pos_deleted_orders` | order id | One row per soft-deleted order: `seq`, `json`, `deleted_at` | FINANCIAL, PERSONAL_PII | tombstones | VERIFIED_EXISTING (Phase 1B) |
| `backup_history` | `backup_id` | Backup runs: time, revision, sizes, SHA-256, destination, status, verification, reason, error | INTERNAL, DEVICE_LOCAL | Local history; never pruned | VERIFIED_EXISTING (Phase 1) |
| `auth_users`, `auth_devices`, `auth_sessions`, `auth_settings`, `auth_audit`, `auth_notification_reads`, `auth_activations` | user_id / device_id / sha256(token) / key / id | Local individual accounts (`lib/local_accounts.dart`): username, role, linked employee id, per-user grants, PBKDF2 password/PIN verifiers, owner TOTP secret, trusted devices, session verifiers (token never stored), one-time activation code verifiers (72 h, 5 tries), idle-lock and "Bireysel giriş zorunlu" settings, security audit. **Never in the state JSON, never projected to the cloud**; travels only inside the encrypted backup. | SECRET (verifiers, TOTP secret), DEVICE_LOCAL | Control plane (A2) maps users ↔ `nohut_private.app_users`; local verifiers are never uploaded | PROPOSED_V5 (A3/A4) |
| `sync_outbox`, `sync_state` | — | — | — | Spec §4.4 | PROPOSED_V5 |

**History-loss finding (resolved in Phase 1B):** `PosStore.deleteOrder` physically removes the order, its print jobs, staff notices and terminal attempts. It also deletes the matching `command_receipts`; only the request IDs remain in `deleted_requests`. **Phase 1B change:** deletion is now an audited soft delete.
- The order, its print jobs, staff notices and terminal attempts move unchanged into `deletedOrders`, together with `deletedAt`, `deletedBy`, `deletedByStaffId`, `reason` and `requestId`.
- Command receipts are **kept**. Their IDs are also listed in `deleted_requests`, so a replay is refused.

---

## 2. `state_snapshot.payload` top-level keys (29)

Every key below is registered in `lib/sync_registry.dart`. CI fails if a new key appears in the source without an entry.

| Key | Written by (function / file) | Content and stable ID | Class | Proposed cloud target | Sync / retention policy | Status |
|---|---|---|---|---|---|---|
| `employees` | `emptyPosState`, finance/personnel UI | `{id:int, name, role, active}`. ID is stable and never reused. | PERSONAL_PII, INTERNAL | `employees` | POS→Cloud. Deactivate, never delete. Keep attribution. | VERIFIED_EXISTING |
| `orders` | `newLocalOrder`, `addOrderBatch`, payments, cancellations, platform demo | Local Masa/Gel-Al orders and demo platform orders (detail in §3). ID `int` from `nextId`. | FINANCIAL, PERSONAL_PII, INTERNAL | `orders`, `order_batches`, `order_items`, `payments`, `order_events` | Full history. Phone protected and never printed. | VERIFIED_EXISTING |
| `deletedOrders` | `PosStore.deleteOrder` (Phase 1B) | Soft-deleted orders, each `{orderId, deletedAt, deletedBy, deletedByStaffId, reason, requestId, revision, order, related{printJobs, staffNotices, terminalAttempts}}` | FINANCIAL, PERSONAL_PII, INTERNAL | `orders` (deleted_at tombstone) + `audit_logs` | Never erased. Excluded from reports exactly as before. The archived order follows the `orders[]` field rules. | VERIFIED_EXISTING (Phase 1B) |
| `nextId` | `newLocalOrder` | Monotonic order ID sequence (starts at 1200). | INTERNAL | — | Single-writer authority, not replicated. | VERIFIED_EXISTING |
| `printJobs` | `queueLocalKitchen`, `queuePaymentReceipt` | `{orderId, batchId, kind?, state (incl. `Yazdırılmadı` = never printed, waits for Fiş Yazdır), createdAt, attempts, error, spooledAt, manualAt? (set when someone pressed Fiş Yazdır), requestedBy?, language? (guest's slip in `en`/`ar`; the text stays Turkish), snapshot{order{id,dailyNumber,numberDay,source,table,createdAt,pickupChannel,customer{name,time}}, batch}, text?}`. Key: (`orderId`, `batchId`). | INTERNAL, PERSONAL_PII (name/time only; phone excluded since this PR) | `receipt_snapshots`, `print_jobs` | Audit only. Never replayed on another machine or after restore. | VERIFIED_EXISTING |
| `settings` | many | Business and device settings (§4). | INTERNAL, DEVICE_LOCAL | `restaurant_settings` (business keys only) | Printer/paper/device keys stay local. | VERIFIED_EXISTING |
| `shifts` | `shifts.dart` (Phase 5C) | `{id, employeeId, employeeName, start, end?, source ('pos'|'remote'|'manual'), breakMinutes?, note?, createdAt?, updatedAt?, voided?, voidedAt?, voidReason?, corrections[{at, byId, by, before, after, reason}]}` | PERSONAL_PII (employee name, hours), INTERNAL | `shifts` | Mesai Başlat/Bitir; V6.0 manual own entries (`workforce.dart`, source `manual`), voided not deleted. Never deleted; corrections are appended, visible to the employee. | VERIFIED_EXISTING (Phase 5C) |
| `shiftPlans` | `workforce.dart` (V6.0 W1) | `{id, employeeId, employeeName, date, start, end, endsNextDay, dayOff, breakMinutes, note, cancelled, createdAt, createdBy, updatedAt, updatedBy, history[{at, by, byId, action, before}]}` | PERSONAL_PII (name, planned hours), INTERNAL | `shift_plans` | Vardiya: employee-managed future plan, no approval; cancelled not deleted; never becomes pay. | IMPLEMENTED_TESTED_PR39 (not merged/deployed) |
| `timesheetWeeks` | `workforce.dart` (V6.1 W2) | `{id, employeeId, employeeName, weekStart, submittedAt, noWork, minutes, history[{at, minutes, noWork, entries[{id, start, end, breakMinutes}]}]}` | PERSONAL_PII, INTERNAL | `timesheet_weeks` | Weekly Mesai submission = communicated, not approved; every snapshot kept. | IMPLEMENTED_TESTED_PR39 (not merged/deployed) |
| `employees[].payHistory` | `payroll.dart` (V6.0 W3) | `[{effectiveFrom, payType, rateCents, setAt, setBy}]` | FINANCIAL (wage), PERSONAL_PII | `employee_wage_history` | Append-only effective-dated rates; hours use the rate of their day. | IMPLEMENTED_TESTED_PR39 (not merged/deployed) |
| `employees[].payrollEligible` | `payroll.dart` (owner rule 2026-11-27) | bool; absent = eligible | INTERNAL | `employees.payroll_eligible` | `false` keeps a profile (default: the one linked to the owner account) out of payroll, Mesai duty and salary reminders. Set once by default; an explicit later choice is never overridden. | IMPLEMENTED_TESTED_PR39 (not merged/deployed) |
| `finance.payrollPayments` | `payroll.dart` (V6.0 W3) | `[{id, employeeId, employeeName, weekStart, kind (Ödeme/Avans/Düzeltme), method (Nakit/Havale-EFT/Karma), cashCents, bankCents, amountCents, paidOn, note, createdAt, createdBy, reverses?}]` | FINANCIAL, PERSONAL_PII | `payroll_payments` | Immutable record of payments made outside the POS; corrections are reversal rows; status derived. Expense = net payments by week's Sunday month. | IMPLEMENTED_TESTED_PR39 (not merged/deployed) |
| `finance.payrollReviews` | `payroll.dart` (V6.1 W4) | `[{employeeId, weekStart, state, note, at, by}]` | INTERNAL | `payroll_reviews` | Explicit "Ödenmedi" acknowledgement; no money moves. | IMPLEMENTED_TESTED_PR39 (not merged/deployed) |
| `staffNotices` | `recordStaffNotice` | Rolling last 100 `{id, orderId, staff, action, table, at}`. | INTERNAL | `audit_logs` | Operational audit. | VERIFIED_EXISTING |
| `productLinks` | `saveProductLink` | Platform product name → POS product ids. | INTERNAL | never | Stays on this PC. | VERIFIED_EXISTING |
| `stock` | `stock.dart` | Ingredients, amounts per dish, counts, purchases, waste. | INTERNAL | never | Stays on this PC. | VERIFIED_EXISTING |
| `dailyTasks` | `daily_tasks.dart` | Opening/closing task list, who ticked what and when. | INTERNAL | never | Stays on this PC. | VERIFIED_EXISTING |
| `floorPositions` | floor plan editor | Table rectangles by table number. | INTERNAL | `pos_tables` | Owner command. | VERIFIED_EXISTING |
| `combinedPayments` | `group_payments.dart` | `{id(ref), accountKey, orderIds, amount, cash, card, received, method, createdAt}`. | FINANCIAL | `payments` (group link) | Append-only. | VERIFIED_EXISTING |
| `terminalAttempts` | `card_terminal.dart` | `{reference, orderId, amountCents, terminalReference, transactionId, …}`. No PAN. | FINANCIAL | `payments` (terminal attempts) | Append-only. No card data, ever. | VERIFIED_EXISTING |
| `cashBook` | `operations.dart` (`cashBook()`) | Legacy `sessions` / `movements` (Kasa Aç/Kapat UI was removed at the owner's request; data kept). | FINANCIAL | `cash_sessions`, `cash_movements` | Preserve history. | VERIFIED_EXISTING |
| `localMenu` | `assets/menu.json` seed, QR sync | Products `{id, name, category, price, active, …}`. | PUBLIC, INTERNAL | `products`, `product_versions` | Versioned (spec §19.3). Old orders keep their frozen name and price. | VERIFIED_EXISTING |
| `internalMenu` | `pos_logic.dart` (custom items) | Cashier custom products. | INTERNAL | `products` (internal) | Never published to QR. | VERIFIED_EXISTING |
| `qrCategories`, `qrCampaigns` | `qr_menu_sync.dart` | Mirror of the public QR catalog. | PUBLIC | `categories`, `campaigns`, `campaign_versions` | Versioned. | VERIFIED_EXISTING |
| `qrMenuSync` | `qr_menu_sync.dart` | Sync bookkeeping `{version, unlistedLocalProducts, …}`. | DERIVED | — | Local. | VERIFIED_EXISTING |
| `qrPublisherDraft`, `qrPublisherDraftRevision`, `qrPublisherDraftSourceSnapshot` | `qr_menu_management.dart` | Unpublished menu draft, its base revision and the published copy it started from. | PUBLIC, INTERNAL | — | Local until published. | VERIFIED_EXISTING |
| `qrMenuAudit` | `qr_menu_remote.dart` | Last 200 phone edits of the QR menu draft (who, when, which record). | INTERNAL | audit_logs | Local; projected with audit logs later. | NEW (phone Menü Yönetimi) |
| `qrPublisherPendingPublish` | `qr_menu_management.dart` | A publish that was sent but not answered `{revision, at, changes, transport, draftSha256}`. `transport` (`local`/`cloud`) names the only path allowed to resolve it; `draftSha256` is the full hash of the draft sent. Blocks edits and a second publish until reconciled against GitHub. | INTERNAL | — | Local only. | NEW (QR redesign) |
| `customers` | `savePickupCustomer` (`customer_accounts.dart`, PR #17 content on main) | Saved Gel-Al customers `{id, name, phone, createdAt, updatedAt}`, used by Açık Hesaplar (open accounts). | PERSONAL_PII | **BLOCKED**: owner and KVKK decision (spec §19.5) | Existing feature: preserve, do not expand. Platform customers are never added. | VERIFIED_EXISTING |
| `reservations`, `reservationSettings`, `orders[].reservation` | `reservation_checkin.dart`, `reservations_panel.dart` (rules: `packages/nohut_core/lib/reservation_rules.dart`) | Year-round bookings: `ref`, status, Istanbul slot as UTC `start`/`end`, `party`, `tables`, guest `name`, full `phone` (staff-created) or `phoneMasked` (online), phone-keyed `customerId` into `customers`, `source`, `note`, `confirmation`, `contactState`/`contactRequestedAt` (manual WhatsApp request), `preorder` (lines priced in kuruş plus an opaque composer line copy; never revenue), `history`, check-in fields, `orderId`. Website requests also carry `cloudId`, `cloudRevision`, `cloudProposal` (guest change/cancel request), `cloudOutbox {decision, revision}` (staff decision not yet sent) `cloudError` and `cloudNotified` (guest notifications already handed to the cloud: `arrived`, `completed`) (`reservation_cloud_bridge.dart`, RPCs `nohut_agent_reservation_inbox`, `nohut_agent_reservation_guest_event`). Bills carry `orders[].reservation {id, ref, tables, party}` and the customer id/name, never the phone. | PERSONAL_PII, INTERNAL | reservation projection (planned; cloud inbox `nohut_private.reservation_inbox` is not authoritative) | Windows authoritative. Owner 2026-12-18: no customer accounts, everything keyed by normalized phone. WhatsApp confirmation only opens wa.me with prefilled text; no paid messaging. | NEW (PR #136) |
| `manualDailyPlatformSales` | `saveManualDailyPlatformSale` (`platform_net.dart`), `PlatformStatement` (`platform_statement.dart`) | One declaration per platform/Istanbul day (`source`, `day`, integer-kuruş `grossCents`, nullable `orderCount`, `createdAt`, `updatedAt`, `voided`, `history` of prior values and change times). Imported partner-panel reports (Yemeksepeti `orderDetails`, Migros Yemek order report; CSV with comma/semicolon/tab, UTF-8 or Windows-1254) add `reportedNetCents` (the platform's own net, only when the report has a net column) and `importedOrders` (`id`, Istanbul `time`, `grossCents`, `netCents`, `status` delivered/cancelled, `note`, optional whitelisted `reportDetails`: products text, delivery/payment type, timestamps, commission/tax/discount/fee cents). Cancelled rows are evidence only, never sales. | FINANCIAL | `platform_day_reports`, `orders` (`report:yemeksepeti:<id>` / `report:migros:<id>`) | Owner 2026-12-21: Yemeksepeti and Migros Yemek days go to Supabase as one `typed_platform` event `reports:core` (full set; current declaration only, no history/notes/report details; imported orders become cloud orders, Delivered/Cancelled). Trendyol Go declarations stay local. Replaces the platform's API/POS orders for that whole day in Genel Bakış, the sales chart and Raporlar (`deliveryNetEstimates(withDailyDeclarations: true)`); never adds to them. Finans month figures are unchanged. Import is atomic, needs a complete-day confirmation and an explicit replace for days with another declaration; identical repeats change nothing; an order id already on another day is refused. Online Siparişler → Yemeksepeti / Migros Yemek shows the rows read-only (no print, accept or platform action); excluding one recomputes the day and keeps history. Nested keys are scanner false positives. | VERIFIED_EXISTING (CSV import: PR #129 port) |
| `finance` | `finance_logic.dart` | `materials` (staff Hızlı Gider rows carry `submittedByEmployeeId`, `submittedByName`; V6 G1), `weeklyPayroll` (incl. `workedMinutes`, `advanceCents`, `bonusCents`), `monthlyFixed` (`activeRanges`, `amountHistory`), `fixedPayments`, `other`, `manualPlatformSales`. | FINANCIAL, PERSONAL_PII (payroll) | `material_purchases`, `expenses`, `fixed_expenses`, `payroll_*`, `platform_sales` | Full history. Payroll restricted to owner and self through RLS. | VERIFIED_EXISTING |
| `marketPrices` | `market_prices.dart` | `tracked`, `priceAlerts`, `storeMatches`, location and refresh settings and status. | INTERNAL | `market_price_history` | — | VERIFIED_EXISTING |
| `integrations` | `platformHub()` | Platform hub v4: demo stores, `menu` per platform, `settlements`, `sequence`. | INTERNAL, FINANCIAL | `platform_order_records`, `platform_menu` | Settlements are financial facts. | VERIFIED_EXISTING |
| `trendyolGoOrders` | `normalizeTgoPackage` + sync (`trendyol_go_readonly.dart`) | Normalized packages (detail in §3.4). Key: `packageId` (+ `orderNumber`). | FINANCIAL, INTERNAL, **TRANSIENT_API** | `orders` (channel=trendyol), `platform_order_records` | Business facts durable. Customer contact fields are transient (see `platform-data-policy.md`). | VERIFIED_EXISTING |
| `trendyolGoReturns` | `TrendyolGoReadonly.syncReturns`, `trendyol_returns.dart` | Trendyol Go returns (İade): claim id, order number, package, items {status, price, reason, customer note, photo links, result}, first seen/closed times. The order row itself is never changed. | FINANCIAL, INTERNAL, TRANSIENT_API | — | Local. | VERIFIED_EXISTING |
| `tgoSyncInfo` | Trendyol sync | Polling cursor/status. | INTERNAL | — | Local. | VERIFIED_EXISTING |
| `tgoOperationAudit` | `trendyol_go_readonly.dart` | `{platform, packageId, orderNumber, action, result, at}`. | INTERNAL | `audit_logs` | Operational audit. | VERIFIED_EXISTING |
| `tgoReviewStoreId` | `trendyol_go_ui.dart` | Store ID for reviews (not a secret). | INTERNAL | `restaurant_settings` | — | VERIFIED_EXISTING |
| `tgoReviewCache` | `trendyol_go_ui.dart` | Cached reviews, including reviewer names. | TRANSIENT_API, PERSONAL_PII | — | Refreshable cache. No CRM. | VERIFIED_EXISTING |
| `platformReviews` | `review_sync_service.dart`, `review_repository.dart` (table `pos_platform_reviews`) | Persistent review repository: platform, supplier, store, reviewId, rating, comment, product names, reply + moderation, firstSeen/lastVerified, read, notification state. No reviewer identity, no raw payloads. | INTERNAL | — (reviews read contract pending) | Kept; never deleted by sync. | PROPOSED_V5 |
| `tgoReviewSync` | `review_sync_service.dart` | Review sync status, diagnostics and window checkpoints. | INTERNAL | — | Local cursor. | PROPOSED_V5 |
| `tgoStoreIdentity` | `review_sync_service.dart`, `tgo_store_identity.dart` | Verified Trendyol store {supplierId, storeId, name, source, verifiedAt}; replaces the hard-coded fallback. | INTERNAL | `restaurant_settings` | — | PROPOSED_V5 |
| `notifications` | `notification_center.dart` | Durable Windows notification history (eventId dedup, read state). No payroll or customer contact data; `recipientEmployeeId` scopes personal reminders to one employee (generic text only). | INTERNAL | — (contract N1 pending) | Capped at 500; unread kept. | PROPOSED_V5 |
| `mobileDevices` | `mobile_pairing.dart` | `{id, name, hash(token), createdAt, revoked}`. | SECRET (token verifier), DEVICE_LOCAL | — (control plane) | Never in the business projection. | VERIFIED_EXISTING |
| `mobileServerId` | `mobile_pairing.dart` | This POS's LAN identity. | DEVICE_LOCAL | — | — | VERIFIED_EXISTING |

---

## 3. Nested entities inside `orders`

### 3.1 Order header
Fields:
- Identity and placement: `id`, `dailyNumber`, `numberDay`, `source` (`Masa`/`Gel-Al`/`Yemeksepeti`/`Trendyol Go`), `table`, `pickupChannel`, `serviceMode` (Gel-Al only: `Paket` manual Teslim Edildi, `Yerinde` full payment = delivered; local, not sent to cloud yet).
- Times: `created`, `createdAt`.
- Status: `closed`, `closedAt`, `cancelled`, `cancelledAt`, `cancelReason`, `tableReleased`, `serviceStatus`, `serviceStartedAt`, `readyAt`, `deliveredAt`.
- `customer` (§3.5) and `customerLinkHistory`.
- `events` (free-text audit strings).
- Correction records: `lineEdits`, `voids`.
- Platform demo fields: `platformAdjustments`, `platformCollection`, `platformCancelledAmount`, `platformSnapshot`, `platformPackageId`, `platformRevision`, `demoRemoteStatus`.
- `terminalPending`.

**Identity gap:** `id` is stable. `dailyNumber` is a display number that is reused every day, so it must never be used as an ID (spec §19.2).

### 3.2 Batches and lines
- **Batch:** `{id (per order, 1..n), staff (name), staffId, time, createdAt, lines}`.
- **Line:** `{productId, productKey, name, price (TL, decimal), qty, removed[], note, components[] (campaign), campaignId, basePrice, adjustmentCents, customItem, voided, originalQty, correction}`.
- **Line identity:** today a line is addressed as `"<batchId>:<index>"` (`checkLines`). That is an index, not a stable ID. PR-04 must assign stable line IDs once at migration (spec §4.4).
- The price is frozen on the line, so historical totals do not depend on today's menu. This is already correct.
- **Duplication finding:** depending on the entry path, a line can carry a **copy of the whole catalog product**: `category`, `active`, `description{tr,en,ar}`, `startsAt`, `endsAt` and catalog `id`. Campaign components carry multilingual `description` too. The same copy is repeated in every print snapshot. These fields are not needed to reproduce the sale, so they are excluded from the cloud allowlist. Phase 1B stores a product-version reference instead (spec §19.6.1).
- **Full nested field list:** `flutter_desktop/lib/sync_field_paths.g.dart` (628 declared paths). It comes from runtime observation of every write in the test suite plus code reading, and every write in CI is validated against it.

### 3.3 Payments, refunds and guest checks
- **Payment:** `{createdAt, method (Nakit/Kart/Platform), amount (TL decimal), received, change, time, by, staffId? (employee id of whoever collected it; set by staff `pay`/`payMixed`/`payProducts`, absent on Windows-cashier rows), productPaymentId? (request id of a staff product payment), productReceipt? (its non-fiscal summary text), guestCheckId?, guestAllocations[], refunds[{amount, reason, createdAt}], reversed, combinedPaymentId?}`. No payment ID exists today; payments are addressed by list index. PR-04 must assign stable IDs.
- **Money storage:** stored as decimal TL `num` and converted with `cents()` everywhere. The cloud should use integer kuruş (spec §11.2).
- **`guestChecks`:** `{id, name, allocations[{key, cents}]}`.
- **`discount`** (Masa / Gel-Al, owner 2026-12-18): `{percent (1–100), reason, by, staffId?, at}`. `orderTotalCents` = line total − round(line total × percent / 100), so revenue, due and reports are net. Set only before the first payment and before any per-person/product split (`applyOrderDiscount`); given by anyone with `payments.take` (Windows or phone action `discount`).

### 3.4 `trendyolGoOrders` row (normalized, no raw payload stored)
- **Identity:** `packageId`, `orderId`, `orderNumber`, `orderCode`, `supplierId`, `storeId`, `packageItemIds[]`.
- **Status and timing:** `status`, `createdAt`, `modifiedAt`, `preparationMinutes`, `pickupEtaState`, `deliveryType`, `deliveryEta`, `pickup`, `testPackage`.
- **Money:** `totalCents`, `paymentType`.
- **Lines:** `lines[{name, qty, unitPriceCents, options[], removed[], extras[]}]`.
- **Other:** `customerNote`, `cancelReason`, `kitchenPrintState`, `kitchenQueuedAt`, `dailyNumber`, `numberDay`. `kitchenManualAt` is a Windows-local print intent timestamp; it is not in the cloud field allowlist, and is consumed before spool I/O. `kitchenPrintError` is the Windows-local printer reason shown beside "Kontrol gerekli"; not in the cloud allowlist.
- **PII stored durably today:** `customerName`, `customerEmail`, `customerPhone`, `deliveryAddress`, `appName`. These are classified `TRANSIENT_API` by V5 §19.4 and are **not** removed in Phase 0. The proposal is in `platform-data-policy.md`.
- **Protection today:** the LAN staff projection (`lan_server.dart` `_staffState`) already strips them.

### 3.5 Gel-Al `customer`
- **Fields:** `{name, phone, time, id? (saved customer)}`.
- **Where they reach:**

  | Destination | Fields | Notes |
  |---|---|---|
  | Print snapshot (`printJobs[].snapshot.order.customer`) | `name`, `time` only | Fixed in this PR. Before, the first ticket froze an empty customer (spec §11.1). |
  | Staff phones (LAN projection) | `name`, `phone`, `time` | Operational. To be reviewed under KVKK. |
  | `command_receipts.payload` | full staff payload, including `phone` | |

---

## 4. `settings` keys

| Group | Keys | Class | Sync |
|---|---|---|---|
| Printer / paper (device) | `printerName`, `printerModel`, `printerMode`, `printerCount`, `receiptTransport`, `paperWidthMm`, `printableWidthMm`, `receiptMarginMm`, `receiptOffsetMm`, `receiptLogoMm`, `receiptSidePaddingMm`, `receiptSplitLong`, `receiptMaxPartMm`, `receiptTopLeadMm`, `receiptScale`, `receiptLayoutVersion` | DEVICE_LOCAL | never |
| Printing policy | `autoPrint`, `autoPrintEnabledAt`, `receiptPolicy` (legacy), `receiptPolicyVersion` | INTERNAL | business setting |
| Platform | `platformDeductionRates`, `tgoKitchenTiming` (legacy), `storeId`, `supplierId`, `acceptFlow`, `open`, `connection`, `cursor`, `lastSync` | INTERNAL | business setting (credentials are NOT here; see §5) |
| Alerts / QR | `onlineOrderSound`, `soundAlerts`, `windowsToasts`, `qrAutoSync`, `migrated` | INTERNAL | business setting |
| Gün Sonu Raporu (§24.7) | `dailyReport` {enabled, time, weekdays, dates} | INTERNAL | business setting (closing time per weekday / special date) |
| Ekran boyutu | `uiZoom` | DEVICE_LOCAL | never (size of the POS on this screen) |
| Fişteki Google yorum kodu | `receiptReviewQr`, `receiptReviewUrl` | DEVICE_LOCAL | never (what this PC prints under a slip) |
| Bekleme süreleri | `lateOrderAlert`, `lateOrderMinutes`, `lateOnlineMinutes`, `tableTimeAlert`, `tableWarnMinutes`, `tableLongMinutes` | DEVICE_LOCAL | never (warnings on this screen) |
| Program sürümü | `seenBuild`, `autoDownload`, `autoUpdate`, `autoUpdateTried`, `skippedUpdate`, `updateAttempt` | DEVICE_LOCAL | never (last program version whose news were shown; fetches / installs by itself; last version it tried by itself; version the owner skipped; build and time of the last Setup it started) |
| Bugün tükenenler | `soldOutToday` | INTERNAL | only its ids, in the `ordering_menu` projection |
| Saat ve maaş fişi | `staffSlip` {auto, from, pay, days, sign, team, lastWeek, error} | DEVICE_LOCAL | never (printed by the PC with the receipt printer) |

---

## 5. Sidecar files (outside SQLite)

| File | Written by | Content | Class | Policy |
|---|---|---|---|---|
| `<db>.finance-sync.dpapi` | `finance_sync_server.dart` → `WindowsVault` | Android finance AES key | SECRET | DPAPI only. Re-pair on a new PC. Never synced or backed up in plaintext. |
| `<db dir>/google-business.dpapi` | `google_business.dart` | Google OAuth tokens | SECRET | Same as above. |
| `%APPDATA%\NohutFalafel\trendyol-go-credentials.dpapi` | `trendyol_go_readonly.dart` | Trendyol API key/secret | SECRET | Same as above. |
| `%APPDATA%\NohutFalafel\yemeksepeti-credentials.dpapi`, `migros-yemek-credentials.dpapi` | `partner_credentials.dart` | Partner credentials | SECRET | Same as above. |
| `%APPDATA%\NohutFalafel\qr-publisher-credentials.dpapi` (+ `QrPublisher\`) | `qr_publisher_client.dart` / settings | GitHub publisher credentials | SECRET | Same as above. |
| `%APPDATA%\NohutFalafel\alarm-tones\*.wav`, `staff-order.mp3` | `order_alerts.dart` | Generated sounds | DERIVED | Regenerated; not backed up. |
| `nohut-backup-<ms>.sqlite3` / `nohut-<ms>.sqlite3` | `operations_ui.dart`, `simple_settings.dart` (`VACUUM INTO`) | **Unencrypted** full DB copy chosen by the user | all classes | Phase 1 replaces these with encrypted backups (AES-256-GCM). |
| CSV exports (`Documents\…`) | `sales_reports.dart`, `operations_ui.dart` | Report rows | FINANCIAL | User files; not managed. |
| Finance PDFs | `finance_ui.dart` | Reports | FINANCIAL, PERSONAL_PII (payroll) | Generated on demand. |
| `Nohut_Market_Takip.nohut.json` | `market_price_tracking.dart` | Market-watch export/import | INTERNAL | User file. |
| Temp `nohut-receipt-*/receipt.png, receipt.bin, job.json` | `receipt_printer.dart` | Print raster, deleted after spooling | DERIVED | Never kept. |

---

## 6. QR menu repository files (`nohutfalafel/qr-menu`)

The POS reads these files (`qr_menu_reader.dart`):
- `cms/catalog-v1.json`
- `cms/menu-prices.json`
- `cms/campaigns.json`
- `cms/pos-managed-status.json`
- `cms/pos-managed-menu.json`

The publisher writes the POS-managed files through `qr_publisher_client.dart`. All of them are PUBLIC.

**BLOCKED:** adding the `nohutfalafel/qr-menu` repository to this session was refused by the session's permission policy. Its client scripts (`cms-live.js`, `cms-pos-live.js`, `menu.js`, `campaigns-data.js`) were therefore not line-audited (spec §1.3). The owner must allow access to that repository, or another session must audit it.

---

## 7. Mobile apps (inventory relevant to sync)

- **Nohut Personel:** `flutter_personel/lib/main.dart`, built as an APK by `flutter-personel-android.yml`.
- **Nohut Yönetici:** `flutter_personel/lib/manager_main.dart`, a separate APK built with `--target lib/manager_main.dart` by `flutter-yonetim-android.yml`. Both share `packages/nohut_core` (`finance_wire.dart`, `management_sections.dart`, `report_period.dart`).
- **Persisted on Android:** secure storage holds the pairing token and the finance key, plus the quick-expense outbox (`expense_drafts.dart`, restaurant-scoped, persisted before send, reuses the request ID).

The phone channel (`assets/staff.html`, served by `PosLanServer` on :8787) keeps only the staff ID and drafts in browser storage.

---

## 8. Open PR / conflict register (at `cbbb130`)

| PR | Branch | Ahead / behind `main` | Assessment |
|---|---|---|---|
| #30 | `claude/inspiring-mccarthy-t5ywuv` | this work | receipt margins, print policy |
| #19 | `codex/nohut-receipt-realistic-preview-20261122` | 14 / 141 | Touches `receipt_preview.dart`, `receipt_printer.dart`, `print-raster.ps1`, `simple_settings.dart` and `main.dart`. **Conflicts** with the merged receipt redesign (#27/#30); needs a manual re-base or closing (owner decision). |
| #17 | `codex/nohut-pos-customer-ledger-20261120` | 0 / 242 | Fully contained in `main`. Can be closed. |
| #16 | `codex/nohut-pos-premium-ui` | 0 / 350 | Fully contained in `main`. Can be closed. |
| #15 | `codex/nohut-pos-online-reports-google` | 0 / 470 | Fully contained in `main`. Can be closed. |
| #14 | `feature/trendyol-go-readonly-20261118` | 30 / 489 | Its Trendyol code was superseded on `main`. The unique remaining piece is the Windows installer (`windows/installer/*.iss`, `build-setup.ps1`), worth salvaging separately. |
| #2 | `codex/staff-sessions-platform-integrations` | 14 / 704 | 73 files, very old, includes `integration_gateway/` (Python) and `nohut-menu/`. Superseded. Close or archive (owner decision). |

No PR was closed or merged as part of Phase 0.
