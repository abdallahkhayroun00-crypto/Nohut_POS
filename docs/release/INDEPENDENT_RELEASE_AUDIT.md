# V2.0 Full Cloud independent release audit

Status: in progress, synthetic tests only; no release or production approval.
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
- Base CI observed successful: Windows 46250732369, Android Personel
  46250732371, Android Yönetici 46250732367, PWA 46250732378, auth 46250732390,
  PostgreSQL 46250732411, HTTP integration 46250732383, capabilities 46250732415.
  These base runs are not test results for subsequent audit changes.

Local tests used Flutter's installed SDK and resolved test dependencies. No
dependency lockfile changes are part of this audit. SQL/large dataset parity
and backend security review remain coordinated with Gemini/Claude; their
reported results are not relabelled as new independent Codex executions.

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
