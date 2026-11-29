# V2.0 Full Cloud independent release audit

Status: in progress, synthetic tests only; no release or production approval.
Code integration complete for #46 (`3602f527`) and #58 (`db987bde`), with exact-head
CI successful. Additional #58 peer review remains pending; physical/client/
privacy/production gates remain open. See the shared progress checkpoint.
**RE-07 and RE-07B are independently verified resolved at Gemini ad79d3e.**
All 76 migrations / 36 SQL suites plus the unchanged sequential and concurrent
visibility regressions pass under both postgres and non-BYPASSRLS ownership.
This closes these specific defects, not all release/physical/deployment gates.
Owner assignment: #39 comment 7254206061. Audited candidate: PR #46
`b6d641be3478b4e8a64283c95ed814c037f36d32`, including main `e44c639`.
Codex branch: `codex/release-audit-v2`. Backend/First Sync remains Gemini's;
applications/authentication remain Claude's. Historical #39 WIP is untouched.

## Findings

| ID | Severity | Evidence / reproduction | Status |
|---|---|---|---|
| RE-01 | High (release provenance) | In the original `release.yml`, dispatch on commit B with an existing input tag on A builds B, then names/uploads artifacts under A's release. `gh release create --target B` does not move an existing tag. | Proposed fix: exact existing tag/HEAD/SHA and product version preflight before all three builds. Lightweight and annotated tags tested; mismatch and missing tags refused. |
| RE-02 | High (release control) | Any matching `v*` tag or manual dispatch previously published a normal public release, despite Full Cloud/physical gates being open. | Proposed fix: draft-only release creation. Publishing the draft later still requires the documented acceptance process. No automatic stable release approval. |
| RE-03 | Coverage gap | Installer smoke test preserves a text sentinel named SQLite; it proves installer file preservation, not application schema/WAL migration. | Added separate regression proving committed uncheckpointed WAL survives real normalization and encrypted recovery. Actual old-to-new executable/Setup upgrade remains physical/isolated Windows acceptance. |
| RE-04 | Evidence gap | Release workflows require configured permanent Android signing, but source inspection alone does not establish the certificate identity on downloaded final APKs. Windows workflow has no Authenticode signing step. | Final APK certificate digests/`apksigner verify`, Windows signature status and Defender results must be recorded on exact artifact hashes. Do not claim signed Windows Setup or disable Defender. |
| RE-05 | Provenance gap | PWA workflow uploads production `dist` separately from `dist-fixtures`; deploy uses `--commit-dirty=true` without explicit commit hash and publishes no per-app source manifest. | Coordinate source-manifest/deployment commit attribution with Claude; do not claim a deployed build matches a commit solely from a successful Pages deployment. |
| RE-06 | Medium (installer process ownership) | Uninstaller reads a persisted `publisher.pid` and forcibly kills that PID with only an `IMAGENAME eq node.exe` filter. A stale/reused PID belonging to a different Node application meets that test. | Source finding, not a demonstrated physical incident. Coordinate lifecycle/ownership verification with Claude before changing his installer implementation. |
| RE-07 | **High — release blocker** | Actual enrolled owner, `SET LOCAL ROLE authenticated`: after begin/upload/chunk-promotion but BEFORE activation, `nohut_qr_menu_view` returns `available=true` and the snapshot draft; migration is still `verifying`, `syncedAt=null`, `staleReason=no_sync`. | Independently verified RESOLVED at da66285 / final ad79d3e: exact sequential fixture passes under both owners. Historical failure retained here; see closure evidence below. |
| RE-07B | **High — RESOLVED at ad79d3e** | da66285: read pauses after its valid old-generation visibility decision; second connection commits one resync promotion chunk; actual authenticated workforce read resumes and returns NEW employee `Chunk Owner` while migration remains `verifying`. | Independently verified: unchanged concurrent runner exits 0 under both owners; writerBlocked=true, reader sees Verified Old Generation. See closure below. |

RE-01/02 are workflow changes only. No business logic, Supabase migrations,
public QR content or production credentials changed. Source metadata records
version/build identifiers separately: desktop `2.0.0+14`, native `2.0.0+2`,
PWA `2.0.0`; native/desktop build numbers need not be equal.

## Executed checks

- `node --test scripts/release/verify-source.test.mjs`: **5 passed**. Temporary
  Git repositories only; no real tags/releases created.
- Flutter targeted existing suites: **99 passed**:
  `owner_money_scenarios`, `sales_collections_reconcile`, `group_payments`,
  `payroll`, `backup_container`, `backup_service`, `migration`,
  `remote_commands`, `remote_operations`.
- `release_financial_recovery_test.dart`: **2 passed**. Seeded 240 varied
  odd-kuruş bills, equal shares, partial cash, mixed payment, cash change,
  per-component refunds, exact guest/open balances, immutable refusal paths.
  One real SQLite WAL upgrade and authenticated encrypted backup/recovery
  preserves historical batches/payments/refunds and command/deletion receipts;
  recovery retains the cloud reconciliation fence. No external I/O.
- Six additional auth/transport/recovery suites: **56 passed** (`local_accounts`,
  `lan_auth_gate`, `windows_agent_setup`, `supabase_agent_transport`, `sync_worker`,
  `sync_outbox_hardening`). Total targeted Flutter tests: **157 passed**.
- **RE-07 regression: FAILED as expected on the affected candidate**, not counted
  among the passing tests. `scripts/release/fixtures/partial-import-visibility.sql`
  preserves the failing security assertion, genuine authenticated-role call,
  synthetic-only database guard and rollback. This standalone release audit
  fixture is separate from the existing foundation suite; green existing SQL
  CI does not cover or resolve the finding.
- Base CI observed successful: Windows 46250732369, Android Personel
  46250732371, Android Yönetici 46250732367, PWA 46250732378, auth 46250732390,
  PostgreSQL 46250732411, HTTP integration 46250732383, capabilities 46250732415.
  These base runs are not test results for subsequent audit changes.

Local tests used Flutter's installed SDK and resolved test dependencies. No
dependency lockfile changes are part of this audit. SQL/large dataset parity
and backend security review remain coordinated with Gemini/Claude; their
reported results are not relabelled as new independent Codex executions.

## Downloaded Setup artifact verification (2026-11-29)

Read-only inspection of run **46250732369**, artifact **15306223123**,
`NohutFalafel-Windows-Setup`, source **b6d641b**:

- Downloaded ZIP SHA-256 matches GitHub's artifact digest:
  `3c79bec76d106e689b589d69ef290ae2cf9955bb7f9282e32a145eec67c98653`.
- Extracted Setup SHA-256 matches its bundled `SHA256SUMS.txt`:
  `8ca953795bd27932f5caf565281e8213a49ecd35030f8f063d5ec607fb0a0a91`.
- PE FileVersion and ProductVersion are **2.0.0.14** (desktop `2.0.0+14`).
- Actual `Get-AuthenticodeSignature` status: **NotSigned**. Do not describe
  this installer as publisher-signed.
- Microsoft Defender was enabled with real-time protection enabled, signature
  **1.463.522.0**. A custom scan of this exact downloaded Setup using
  `MpCmdRun.exe -Scan -ScanType 3 -File <artifact>` completed with exit **0**,
  **found no threats**. No protection setting was changed.

The executable was **not run**. This scan does not establish clean install,
SmartScreen reputation, absence of runtime behavioral detections, another
antivirus result, or resolution of the reported restaurant-PC incident.
Physical checks and exact incident metadata remain necessary. No production
profile, database, credential or QR publication was touched.

PR #58 CI at c475962: release-source regression **46252419892 passed**;
actual HTTP/PostgreSQL **46252419950 passed**; Windows build **46252419922**
was still running when this evidence was recorded. Backend stress result
cb968db and its subsequent SQL changes belong to Gemini's report, not to this
downloaded b6d641b artifact.

## RE-07 reproduction and required re-verification

Create a **new disposable localhost database** named
`synthetic_release_visibility_audit` with the CI auth stub and all canonical
migrations applied under the tested migration owner. Never use a hosted or
restaurant database. In that isolated database run:

```sh
psql --dbname=synthetic_release_visibility_audit --set=ON_ERROR_STOP=1 --file=scripts/release/fixtures/partial-import-visibility.sql
```

Observed on PostgreSQL 16.6 for both ownership modes at cb968db:

```text
73 migrations applied
BEFORE ACTIVATION available=true, stamp=0123456789abcdef,
syncMeta={stale:true, syncedAt:null, staleReason:no_sync, sourceRevision:10}
P0004 RE-07: authenticated client can read an unactivated snapshot
```

The failure is **premature same-tenant projection visibility**, not evidence of
cross-tenant leakage. A stale badge is insufficient to isolate staged imports.
Chunk RPCs commit changes in live tables across calls, while current authorized
read RPCs return those facts before final activation. Gemini owns the correction:
preserve isolated generations and atomically expose verified data; review all
read/capability/command paths, middle-chunk reads, failure/abort after partial
promotion, resync preserving the previous verified generation, simultaneous
readers and lost activation acknowledgement. The fixture accepts a proper
permission/prerequisite refusal or an unavailable response; it must fail if
`available=true` before activation. Existing authorization is explicitly checked
before running the test so a broken session setup cannot masquerade as the fix.

Independent follow-up at **da66285**: all **75 migrations / 36 SQL suites** and
this exact original sequential fixture **PASS under both ownership modes**.
Actual before-activation QR response is `available=false`, with no draft stamp.
This resolves the sequential defect; it does not resolve the race below.

## RE-07B concurrent resync regression (historical failure, now resolved)

`scripts/release/concurrent-visibility.mjs` runs against a fresh migrated
synthetic localhost database only. Install the pinned test dependency with
`npm ci --prefix supabase/ci`. Set `NOHUT_SYNTHETIC_TEST=1`, `PGHOST=127.0.0.1`,
`PGPORT`, `PGUSER` and a fresh `PGDATABASE=synthetic_release_visibility_<suffix>`
containing the CI auth stub and canonical migrations, then run:

```sh
node scripts/release/concurrent-visibility.mjs
```

It constructs a valid prior active migration and a new uploading resync. The
old verified employee is `Verified Old Generation`; the new staged employee
is `Chunk Owner`. A disposable-DB scheduling wrapper calls the original
visibility helper, preserves its decision/locks, then pauses the reader on an
advisory barrier. A second connection promotes one of two batches. The actual
`SET LOCAL ROLE authenticated` workforce RPC then resumes. The production
migrations are not edited. The scheduling hook is restored afterwards; only
synthetic fixture records remain for inspection.

Observed under both **postgres** and **NOSUPERUSER NOBYPASSRLS cloud_migrator**:

```text
writerCommittedBeforeReadResumed=true, writerBlocked=false
migrationStatus=verifying, employee.name=Chunk Owner
FAIL RE-07B: concurrent read crossed a valid visibility decision into an unactivated generation
REGRESSION EXIT 1
```

The check and subsequent payload SELECTs are separate statements in VOLATILE
RPCs. A mid-call promotion can commit between them. Reads need a consistent
verified-generation snapshot or a matching transaction-spanning reader/writer
serialization protocol; a preliminary boolean gate is insufficient. Gemini
owns the correction. The regression accepts prior verified data or the
documented refusal, never newly promoted partial facts. The workflow
`nohut-release-audit.yml` now runs BOTH the original sequential assertion and
the concurrency regression under both owners, **without continue-on-error**.
The check failed on da66285 as intended. The canonical ad79d3e fix now passes
it unchanged; no assertion was removed or weakened.

Do not remove/skip these assertions. Canonical fix request: #46 comment
**7254718762**. Independent closure evidence: #46 comment **7255032902**.

## Verified closure at ad79d3e (2026-11-29)

Gemini's `20261129024000_nohut_re07b_atomic_visibility_lock.sql` is integrated
unchanged into this audit branch. Readers hold a per-restaurant shared
transaction lock; promotion/activation/abort take the matching exclusive lock.
Independent fresh PostgreSQL 16.6 databases under both owners show:

```text
76 migrations applied; all 36 SQL suites PASS
Original sequential RE-07: available=false, no draft stamp, PASS
writerCommittedBeforeReadResumed=false, writerBlocked=true
migrationStatus=verifying, employee.name=Verified Old Generation
PASS concurrent generation visibility; EXIT 0
```

The exact previously failing scheduling test now passes without modification.
Historical failure descriptions and CI logs above remain evidence of the
regression caught; they do not represent the current ad79d3e result. RE-07 and
RE-07B holds are lifted. The integration checkpoint below records subsequent
exact-head CI and owner-authorized merges, including the still-pending extra
peer-review request. RE-05/06 client requests and physical/privacy/production
gates remain separate outstanding work.

## Integrated checkpoint and APK artifacts

The owner authorized integration after the unchanged tests and required CI
passed. #46 merged at `3602f527bde3aeac560acdcce764d94e825b000c`; #58 at
`db987bde75a0556d4c4dd7453f81385448c8d52c`. The extra peer-review request was
not received before integration and is not claimed as completed. This is not
blanket approval of Full Cloud release or production activation.

Downloaded exact ad79d3e APK artifacts: Personel **15308118916** (run
46256353663), Yönetici **15308346291** (run 46256353666). ZIP SHA256 values
match GitHub artifact metadata. Checksum-verified official Android build-tools
36.0.0 `apksigner verify --verbose --print-certs` succeeds for both: APK Signature
Scheme v2, one signer, shared certificate SHA256
`a7b06f4737632c49e6c764ad81227d32cfde808ec3b2075daa06356fbd98f009`.

| App | Package | Version / code | APK SHA256 |
|---|---|---|---|
| Personel | com.nohutfalafel.nohut_personel | 2.0.0 / 2 | fbf29a723c440d0b2d447b530ecc32e9e6f3107c285a2ac89818a5733d85dd7d |
| Yönetici | com.nohutfalafel.nohut_yonetim | 2.0.0 / 2 | 883760b85bb4c5583c2c647f1b9ccc96ffe0c950478923183a23d97506b9c3bf |

No APK was installed/executed, no private key accessed, no application signed
by this audit. Signature validity and matching these two artifacts do not
prove in-place upgrade against the owner's actual installed certificate.
Physical upgrade/certificate comparison remains required. Evidence also in
#58 comment **7255157757**. No live credentials/data/transactions were used.

## Remaining release gates

1. Integrate the agreed #46 backend and #55/#57 convergence under independent
   review. Verify exact candidate SHA, complete combined CI and Full Cloud E2E.
2. Owner-authorized provisioning and one-click sync must work on the approved
   Windows installation; no third First Sync, no service-role key in clients,
   no additional prompt at the click after secure prior provisioning.
3. Actual encrypted recovery on another Windows account/device using owner-held
   recovery material; prove DPAPI credentials require the intended reprovisioning.
4. Exact Setup hash: clean install, real previous-version upgrade, uninstall/
   reinstall, rollback via preserved safety backup, SQLite/WAL and integrations
   intact, no historic print or platform mutation replay. Keep Defender enabled;
   report detection metadata if any. Do not promise all detections are resolved.
5. Real Android upgrade for both roles with the permanent certificate; iPhone
   Safari LAN/PWA install, refresh, offline and session revocation; physical
   printer/InPOS tests. No real financial/provider action without authorization.
6. Owner visual acceptance, configuration/privacy/KVKK gates, verified artifacts
   and deployment provenance, final release notes. No stable v2.0.0 until passed.
