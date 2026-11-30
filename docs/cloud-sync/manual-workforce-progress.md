# Manual workforce owner correction — PR #101

Owner decisions: no automatic attendance, no manager approval, no new break deductions, no arbitrary 16-hour maximum. Preserve existing historical records and payroll. Planned Vardiya never creates actual Mesai.

## Implemented candidates
- Windows/LAN authoritative manual writes, full elapsed time for new entries and copied plans, legacy deductions preserved on edits.
- Android and LAN form break inputs removed. PWA old clock buttons removed, current self-scoped weekly read added.
- Windows manual remote executor and durable receipts; review-only queue admission and long-plan SQL in disposable PostgreSQL.
- PWA isolated manual editor and payload builder at efca28f; tests at 220b8a9. Saving disabled by default. Editor not mounted in the live app.

## Verified evidence
- At cb20be97c357f80aa8bdb374901b1c35c6f9990d: PostgreSQL run 46529101851 completed successfully (both review SQL and synthetic cases), PWA run 46529101648 and auth run 46529101856 successful. New editor tests not yet verified.
- PR #97 Windows run 46526223913 failed SQLite native asset checksum; do not bypass verification.

## Release blockers
- Existing own-week RPC omits updatedAt on work/plan rows: add exact versioned read contract before edits can be wired.
- Existing PWA command transport still maps shift to legacy clock_in_out: use explicit manual kinds, authenticated scope, stable request ID and confirmed status; no silent retries.
- Current cloud snapshot cannot prove Windows availability. Do not enable remote write until authority and deployment gates are verified.
- Complete Android/PWA/manual-command integration and verify latest CI, production migration plan, and physical device acceptance. Review-only SQL is not a deployment.
- No production data, financial payments, QR menu or deployed services changed.
