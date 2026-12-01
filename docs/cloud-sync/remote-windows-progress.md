# Remote Windows implementation record

PR #97. Historical progress retained separately to avoid overwriting merged sync/authentication records.

- 2026-11-30 — ChatGPT: owner-approved remote Windows launch isolation on `chatgpt/remote-windows-client` (#28). Separate entry before cashier initialization and conditional identifier/PIN + owner verification/device approval UI now implemented; synthetic tests authored, CI pending. Native owner-only HTTPS Supabase auth adapter, separate DPAPI refresh session, conditional MFA, owner overview dashboard and disabled-by-default command RPC adapter added. All candidate flags remain off; synthetic tests authored, CI pending. Server-side independent trusted-device proof/PIN enforcement, staff approval, freshness/heartbeat, full UI and physical two-network tests remain. Existing yonetici remote permission surface reused without primary Windows grants; no live changes. See `docs/contracts/v1/remote-windows-client.md`.

## Reconciliation checkpoint

- Previous Windows CI failed only on the schema inventory scanner mistaking a remote session field for persisted POS state. Fixed in af40597; new CI required.
- Reconcile remote launch entry with main 3701c0f while retaining the incremental worker and normal cashier launch behavior.
- Remote Windows remains disabled by default; no production operation or remote account enrollment performed. Trusted device proof, approval, server authorization, live freshness and physical two-network testing remain release blockers.
