# Remote command worker lifecycle — candidate

The existing Windows remote worker was not instantiated by ManagerDesktop. An authenticated poll is distinct from an incremental-sync ACK, static cloud capability, or internet connectivity.

This change adds a lifecycle fence before and after network waits, immediate stop with draining, and conservative local successful-cycle evidence (15 seconds). The production worker is still not started by this PR; no new authority or live cloud writes. A durable receipt remains pending if execution completed but shutdown/recovery prevents acknowledgment. The caller must drain stop before disposing the database or transport. Next: integrate one worker in the authoritative Windows lifecycle only, with current active epoch, verified provisioning and recovery fence, and a scoped server-side heartbeat bound to successful authenticated command polling. Never enable remote save from local time, a cached snapshot, or anonymous internet reachability. Preserve Windows-only integrations and QR publication.

Tests: synthetic poll expiry; stop during validation; lifecycle fence during claim; existing receipt replay. CI required. No migration deployed or physical acceptance.
