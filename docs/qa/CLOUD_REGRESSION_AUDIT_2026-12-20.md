# Cloud regression audit — first remediation pass
Baseline: main 9332ba06a4cd2b37d953c8d5fa072602d0380c2b (#151). Scope: source inspection of shipped Flutter cloud app, TypeScript BFF, Windows remote execution, selected migrations and CI. Repository tree inventoried (1,357 entries); not a complete source/security review. No production access, deployment, deletes or account mutations.

| Severity | Finding and evidence | Proposed remediation |
| --- | --- | --- |
| P0 | flutter_personel/lib/pos_api.dart requestId() generated android_timestamp_random while CloudCommandChannel requires UUID, and PostgreSQL takes uuid. | Generate canonical random v4 IDs; validate exact format; verify echoed IDs. |
| P0 | cloud_link.dart staffBootstrap returns revision 0, but staff_commands.dart rejects a mismatching Windows revision. | Only rebase zero-revision create/add with explicit table expectation and server-checked prices, inside Windows execution; no rebase for payments, destructive operations or other actions. |
| P0 | Cloud enqueue was interpreted as execution by PersonelController.sendOrder/_write and home.dart clears the cart. | Poll authoritative command status for order writes; preserve cart and request UUID while pending and block edits; label non-order pending writes accurately. Persistent pending journal across restart remains to do. |
| P1 | Windows serializer writes label 'Masa 1', while staff_state and owner_overview parse only digits; closed_at can be null on historical rows marked status='closed'. | Read-only review candidate under supabase/review/order-projection, excludes closed/released rows from open projections and parses both label forms. Paid open tables are not automatically hidden. No data rewrite. |
| P1 | Old pending link requests are omitted after one day but still count toward the limit of 30; same-client retry doesn't refresh their age. | Review candidate exposes pending requests to existing authorized approval RPC, unchanged authorization. |
| P1 | Talepler is hidden when cached grants do not include staff.manage. | Show disabled explanatory tile without granting permission; owner/member authentication and approval continue to be enforced server-side. Existing omer1 owner must use owner verification, not create a duplicate. |
| P1 | On Gel-Al, Flutter sends serviceMode and contact name/phone but command validator accepts only customer.time. | Preserve privacy contract, fail explicitly for unsupported Yerinde/contact fields; accept default Paket without extra field. |
| P1 | Platform UI supplies action, cloud adapter overrides it with missing operation. | Preserve action when operation absent. |
| P1 | Missing work request ID mapped to one cached UUID ('work:'). | Reject missing identity early. |
| P2 | Unexpected username-status response treated as 'new' by BFF. | Fail closed as unavailable. |
| P2 | Overlapping request-list polls and unmounted dialog callbacks. | Serialize list loads and guard mounted. |

## Follow-through from Windows and identity source inspection
- P1 source cause: main.dart _closeTable calls pos_logic.dart closeLocalTable, which set closed and tableReleased but never closedAt. New closes now record the real UTC closure time; closePickup had the same omission. No invented dates for historical records.
- P1 remote Windows mirror previously selected legacy closed orders outside its requested business-day window; review SQL fixes the read predicate, preserving historical orders inside the requested window.
- P1 staff_state emitted employee UUID strings but Flutter expects local integer IDs. Review SQL joins the existing employee_source_ids mapping instead; it must never guess based on display name.
- P0 unresolved identity mapping: mobile nohut_decide_link (20261219110000...) invokes link_decide with NULL pos_employee_id. Windows' executor refuses every command from an actor without an active employee ID. Phone approval alone can therefore create a valid member unable to perform operations. Approve with an explicit employee on Windows for now, and design/test an authorized non-destructive employee-linking workflow for existing accounts. Do not approve a duplicate owner or infer employee identity from name.
- Security follow-up: member registration uses a five-digit PIN and public username status RPC; audit rate limits, device/session revocation, cross-client permissions, and owner MFA on staging. Do not treat existing tests as proof of universal RLS safety.

## Verification plan
- Flutter tests: generated UUIDs, identity mismatch, same request on status, Windows empty-table conflict/replay, API mocks.
- PostgreSQL disposable CI: candidate projection with prefixed labels, closed legacy row, existing tenant isolation and old pending request visibility. Candidate is NOT in migrations and must be promoted after full review and an isolated test.
- PWA BFF malformed username status test.
- CI must pass on this branch before installing any artifacts. Local Flutter/Dart/PostgreSQL unavailable; npm offline dependency cache incomplete.
- No merge or deployment. Publishing the PWA could affect production; do not do it before owner review.

## Remaining open work (not verified defects)
- Full review of every module, all prior migrations and live schema/RLS; validate role/employee linking, owner recovery and rejection/re-registration edge cases.
- Payment/close/action concurrency: zero revision still fail-closed; need action-specific preconditions or an authoritative version contract (not an unsafe global revision override).
- Report totals/date amendments, historical prices/rates, payroll, Mesai/Vardiya confirmation/restart behavior; test partial/mixed payments and offline retries on disposable data.
- Platform integrations and printer hardware, receipts, notifications/realtime, LAN/Windows upgrade, PWA caches, permanent APK signing and physical device smoke tests.
- Actual number of affected historical rows and omer1 account state require authorized read-only production diagnosis. Never delete historical sales or recreate a privileged account to bypass verification.

## Second pass (Claude Code, independent review of the first pass)
Read-only production diagnosis (no writes): 181 Trendyol + 156 Masa rows have `status='closed'` (or delivered) but `closed_at` null; only **2 Masa + 10 Gel-Al** orders are open by the POS's own `status`. `pos_tables.label` is `Masa N` for all 5 tables. `nohut_private.commands` is empty: no cloud command has ever been queued successfully. The stray duplicate `omer1` request is already `rejected`; the real `omer1` is the owner (password + TOTP verified, employee 1).

Kept from the first pass (verified): UUID request ids + echo check, order confirmation polling with cart retention, zero-revision rebase on Windows only for create/add with table precondition and server-checked prices, `closedAt` on table/pickup close, Talepler explanatory tile, BFF fail-closed username status, platform action mapping, missing work id.

Changed:
- **Projection is a real migration, not a full function copy.** `supabase/review/order-projection/projection.review.sql` re-created three live functions from an older text (it would also have changed the employee list to the 3 rows in `employee_source_ids`). Replaced by `20261220130000_nohut_open_orders_projection.sql`, which patches the live definitions in place by exact anchors (fails if an anchor is not found exactly once): open = `closed_at is null and status <> 'closed' and not table_released and not cancelled`; table parses `Masa N`; old pending device requests stay visible; Gel-Al `serviceMode` Paket/Yerinde accepted (Windows already supports it). Dry-run on production inside a rolled-back transaction: anchors match; open orders become 2 Masa + 10 Gel-Al. The review test moved to `supabase/tests/open_orders_projection_test.sql` (+ serviceMode/contact cases). Full migrations + tests pass on local PostgreSQL 16.
- **Gel-Al from the cloud no longer throws** when name/phone are typed: in cloud mode the form hides name/phone (privacy contract, enforced server-side in `enqueue_command`) and sends only the time; Yerinde works after the migration.
- Order confirmation waits ~20 s (Windows polls every 5 s) instead of ~6 s; a Windows rejection shows the POS's own Turkish message.
- Windows Kullanıcılar: `_run` swallowed every non-`LocalAuthException` error (buttons such as "Cihaz PIN'ini sıfırla" could do nothing visible). Every failure now shows a message; the PIN reset says it affects only restaurant Wi-Fi (LAN) devices, not cloud sign-in.

Still open (not fixed here, not claimed):
- **Cloud payments / close / move / edit still conflict**: Windows requires the exact database revision and the cloud snapshot has none. Needs per-order preconditions (e.g. expected due amount) on both validator and Windows; planned as the next change.
- `test-yonetici` / `test-personel` have no employee link, so `enqueue_command` refuses all their writes (`actor not linked`); link them to an employee on Windows or use them read-only.
- Projection snapshot-visibility guard (RE-07) for staff_state / owner_overview / mirror_orders during a chunked resync (PR comment), employee id shape in staff_state, the 7 old unpaid Gel-Al orders (19 Nov–6 Dec) that are genuinely open on the POS and must be closed there.
