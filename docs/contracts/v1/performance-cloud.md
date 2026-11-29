# Cloud Performance Projections v1 (`Performansım` & `Ekip Performansı`)

Status: **Implemented / Tested (pending independent cross-review)**.

## Purpose
Mirrors Windows-authoritative calculations from `flutter_desktop/lib/personal_performance.dart` (`personalPerformance` and `teamPerformance`) to Android/PWA clients with zero new performance math in SQL.

## 1. Windows Agent Push RPC
- **RPC:** `public.nohut_agent_report_performance(p_token text, p_payload jsonb)`
- **Payload:** `{ range: "day"|"week"|"month", businessDay, from, to, people: [...], unassigned: {orders, salesCents}, totals: {orders, salesCents, workedMinutes}, note, calculatedAt, sourceRevision }`.
- **Guards:** Forbidden secret key rejection (`42501`), monotonic `sourceRevision`, `from <= to`.

## 2. Authenticated Client Read RPCs
- **Self (`Performansım`):** `public.nohut_personal_performance_view(p_device_id, p_client, p_permission_version, p_range default 'day')`
  - Gated on `shifts.self`. Derives `pos_employee_id` strictly from `auth.uid()` (never accepts a client-supplied employee ID). Always returns `collectionsAttributed: false`.
- **Manager (`Ekip Performansı`):** `public.nohut_team_performance_view(p_device_id, p_client, p_permission_version, p_range default 'day')`
  - Gated on `staff.view` (`yonetici`/`windows`; denied on `personel`). Returns `{ status: "ok", team: { range, businessDay, from, to, people, unassigned, totals, note, calculatedAt }, syncMeta }`.
