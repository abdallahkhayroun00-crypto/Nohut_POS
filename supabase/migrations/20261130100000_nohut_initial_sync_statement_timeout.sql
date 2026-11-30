-- First-sync promotion hit PostgREST/role statement timeouts in production
-- (2026-11-30 13:55-13:57 UTC: 13/13 batches staged, 0 promoted, two
-- "canceling statement due to statement timeout" on promote requests).
-- The Windows agent calls these RPCs through PostgREST as `anon`, whose
-- role timeout is short. `set_config('statement_timeout', ...)` inside a
-- function does not extend the statement already running (verified on
-- Postgres 16), so the in-body call in activate never helped.
-- PostgREST 12.2+ hoists a function's own `statement_timeout` setting into
-- the request transaction before the call (db-hoisted-tx-settings default),
-- so a function-level setting is the supported way to give only these
-- bounded, idempotent steps more time. A timeout still rolls the whole call
-- back, so retries stay safe. No data or grants change here.
begin;

alter function public.nohut_agent_promote_initial_sync_chunk(text, uuid, integer, text, integer)
  set statement_timeout = '120s';
alter function public.nohut_agent_activate_initial_sync(text, uuid, integer, text)
  set statement_timeout = '120s';
alter function public.nohut_agent_upload_snapshot_batch(text, uuid, uuid, text, integer, text, jsonb)
  set statement_timeout = '60s';

commit;
