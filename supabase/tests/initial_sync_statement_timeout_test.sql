-- The first-sync heavy steps carry their own statement_timeout so PostgREST
-- hoists it into the request transaction (20261130100000).
do $$
begin
  assert (select 'statement_timeout=120s' = any(proconfig) from pg_proc
           where oid = 'public.nohut_agent_promote_initial_sync_chunk(text, uuid, integer, text, integer)'::regprocedure);
  assert (select 'statement_timeout=120s' = any(proconfig) from pg_proc
           where oid = 'public.nohut_agent_activate_initial_sync(text, uuid, integer, text)'::regprocedure);
  assert (select 'statement_timeout=60s' = any(proconfig) from pg_proc
           where oid = 'public.nohut_agent_upload_snapshot_batch(text, uuid, uuid, text, integer, text, jsonb)'::regprocedure);
  -- search_path stays pinned.
  assert (select 'search_path=""' = any(proconfig) from pg_proc
           where oid = 'public.nohut_agent_promote_initial_sync_chunk(text, uuid, integer, text, integer)'::regprocedure);
end $$;
