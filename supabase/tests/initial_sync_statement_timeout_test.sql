-- Promotion keeps its own function-level statement_timeout (20261130135930)
-- so PostgREST hoists it into the request transaction; search_path stays pinned.
do $$
declare cfg text[];
begin
  select proconfig into cfg from pg_proc
   where oid = 'public.nohut_agent_promote_initial_sync_chunk(text, uuid, integer, text, integer)'::regprocedure;
  assert 'statement_timeout=15s' = any(cfg), cfg::text;
  assert 'search_path=""' = any(cfg), cfg::text;
end $$;
