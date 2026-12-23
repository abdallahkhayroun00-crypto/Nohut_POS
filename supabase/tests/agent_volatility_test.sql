-- The API runs a STABLE function in a read-only transaction, where the token
-- check of a Windows agent (SELECT ... FOR UPDATE) fails.
do $$
declare bad text;
begin
  select string_agg(p.oid::regprocedure::text, ', ') into bad
    from pg_proc p where p.pronamespace in ('public'::regnamespace, 'nohut_private'::regnamespace)
     and p.provolatile <> 'v' and p.prosrc ~* 'authenticate_windows_agent|for\s+(no\s+key\s+)?(update|share)';
  if bad is not null then raise exception 'must be VOLATILE, they lock a row: %', bad; end if;
end $$;
