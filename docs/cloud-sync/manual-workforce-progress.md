# Manual workforce owner correction — PR #101

Owner rules: no automatic attendance, manager approval, new break deductions or arbitrary 16-hour cap. Preserve historical records and payroll.

## Implemented in the draft
- Windows/LAN manual work and planning save; new records count full elapsed time, historical deductions preserved on edits.
- Android and local browser break inputs removed. PWA self-scoped weekly reads and manual add/edit sheets (save disabled).
- Windows manual remote executor and durable receipts; review-only SQL queue admission and 18-hour plan/attendance projection tests.
- Versioned own-week review SQL and original notes retained for edits; timestamps normalized at Windows without dropping microseconds.
- Typed PWA queue adapter and request status recheck without re-enqueue (4f13484, tests 5389ad5). The adapter is not connected to a live production data source.

## Verified evidence
- At 502fac8: PWA 46531241360, auth 46531241120, PostgreSQL 46531241164, HTTP 46531241375 successful. Windows and both APK jobs cancelled after newer pushes, not passed.
- At 2b5093a: PWA 46531812359 successful; other checks were still in progress at inspection.
- At ed77724: PostgreSQL 46530108807 and HTTP 46530108967 successful, including review-only duration and queue SQL.
- #97 Windows 46526223913 failed native SQLite checksum. Do not bypass asset verification.

## Remaining release gates
- Production PWA cloudSource still deliberately uses offlineChannel; readSnapshot always returns posOnline=false. Verified authority heartbeat and current authenticated session/permission scope are prerequisites to connecting the editor, not just a fresh data timestamp.
- Status recheck currently lives in a single editor instance; persist/recover pending request identity across closing the sheet or reconnecting before activation. No automatic resubmission.
- Finish Android cloud manual write parity, verify latest Windows/APK builds, prepare safe production migration and physical cross-device acceptance.
- Avoid more churn while full build CI completes. No production data or deployments, payments, or public QR changes.
