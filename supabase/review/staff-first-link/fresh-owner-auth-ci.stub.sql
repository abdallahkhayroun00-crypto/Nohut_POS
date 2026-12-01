-- DISPOSABLE CI ONLY. Never apply to a live auth schema.
-- Created as postgres in a fresh CI database, not as a migration.
\set ON_ERROR_STOP on
create table auth.sessions(
  id uuid primary key,
  user_id uuid not null,
  aal text,
  created_at timestamptz,
  not_after timestamptz
);
revoke all on table auth.sessions from public,anon,authenticated,service_role;
do $$
begin
  if exists(select 1 from pg_roles where rolname='cloud_migrator') then
    grant usage on schema auth to cloud_migrator;
    grant select,insert,update,delete on auth.sessions to cloud_migrator;
  end if;
end $$;
