-- PR-05B continuation (Claude, on top of ChatGPT's #39): FIRST SYNCHRONIZATION
-- control plane (spec §5).
--
-- Owner decision 2026-11-29: there is NO login in the Windows POS and NO
-- approval step for the first sync. The Windows agent (already enrolled with
-- its scoped, revocable token) runs it by itself. What protects the data is
-- technical, not human:
--   * agent token scope (restaurant + authority epoch come from the token);
--   * a verified-backup SHA-256 must be presented at `begin`;
--   * the snapshot goes to a STAGING table only (live tables untouched, so an
--     abort can never leave half a snapshot behind);
--   * staged counts must equal the manifest, both ways, or the migration is
--     `failed` and nothing is applied;
--   * only then are staged entities applied, in bounded chunks, through the
--     SAME typed appliers the incremental path uses;
--   * checkpoint := (snapshot_seq, snapshot_revision), status `active`.
-- ingest_sync_transaction is NOT redefined (ChatGPT keeps editing it);
-- incremental ingest keeps requiring `active` and resumes at seq+1.
-- KVKK gate (spec §12.2) is unchanged and lives outside SQL: this migration
-- is not applied to the production project without the owner's legal
-- confirmation. Synthetic tests only.
begin;

create table nohut_private.first_sync_manifests (
  restaurant_id uuid not null,
  migration_id uuid not null,
  manifest jsonb not null,
  backup_sha256 text not null check (backup_sha256 ~ '^[0-9a-f]{64}$'),
  primary key (restaurant_id, migration_id),
  foreign key (restaurant_id, migration_id) references nohut_private.sync_migrations
);

create table nohut_private.first_sync_staging (
  restaurant_id uuid not null,
  migration_id uuid not null,
  batch_id uuid not null,
  ordinal integer not null check (ordinal >= 0),
  entity_type text not null,
  entity_id text not null,
  rank integer not null,
  payload jsonb not null,
  applied_at timestamptz,
  primary key (restaurant_id, migration_id, batch_id, ordinal),
  foreign key (restaurant_id, migration_id, batch_id)
    references nohut_private.migration_batches
);
-- A snapshot holds each entity exactly once.
create unique index first_sync_one_row_per_entity
  on nohut_private.first_sync_staging(restaurant_id, migration_id, entity_type, entity_id);
create index first_sync_apply_order
  on nohut_private.first_sync_staging(restaurant_id, migration_id, rank, batch_id, ordinal)
  where applied_at is null;

-- At most one unfinished migration per authority epoch.
create unique index one_open_migration_per_epoch
  on nohut_private.sync_migrations(restaurant_id, authority_epoch)
  where status not in ('active', 'failed', 'safely_aborted');

do $$
declare t text;
begin
  foreach t in array array['first_sync_manifests', 'first_sync_staging'] loop
    execute format('alter table nohut_private.%I enable row level security', t);
    execute format('alter table nohut_private.%I force row level security', t);
    execute format('create policy cloud_first_sync_owner on nohut_private.%I for all to %I using (true) with check (true)', t, current_user);
    execute format('revoke all on nohut_private.%I from public, anon, authenticated, service_role', t);
  end loop;
end $$;

-- Supported snapshot entities and their apply order. MUST mirror the typed
-- categories accepted by ingest_sync_transaction (a SQL test pins the list).
create function nohut_private.snapshot_event_rank(p_type text, p_id text)
returns integer language sql immutable set search_path = '' as $$
  select case
    when p_type = 'employees' and p_id = 'core' then 0
    when p_type = 'typed_catalog' and p_id in ('localMenu', 'internalMenu', 'qrCategories', 'qrCampaigns') then 10
    when p_type = 'shiftPlans' and p_id = 'core' then 15
    when p_type = 'shifts' and p_id = 'core' then 20
    when p_type = 'timesheetWeeks' and p_id = 'core' then 25
    when p_type = 'typed_order' and p_id ~ '^[0-9]+$' then 30
    when p_type = 'typed_platform' then 40
    when p_type = 'typed_print' then 50
    when p_type = 'typed_finance' and p_id = 'core' then 60
    when p_type = 'typed_ledger' and p_id in ('combinedPayments', 'terminalAttempts', 'cashBook') then 70
    when p_type = 'order_archive_marker' and p_id ~ '^[0-9]+$' then 90
  end
$$;

create function nohut_private.apply_snapshot_event(p_restaurant uuid, p_revision bigint, p_type text, p_id text, p_payload jsonb)
returns void language plpgsql security invoker set search_path = pg_catalog, nohut_private as $$
begin
  case p_type
    when 'employees' then perform nohut_private.apply_employee_projection(p_restaurant, p_revision, p_payload);
    when 'typed_catalog' then perform nohut_private.apply_typed_projection(p_restaurant, p_revision, p_id, p_payload);
    when 'typed_finance' then perform nohut_private.apply_typed_finance(p_restaurant, p_revision, p_payload);
    when 'typed_ledger' then perform nohut_private.apply_typed_ledger(p_restaurant, p_revision, p_id, p_payload);
    when 'typed_platform' then perform nohut_private.apply_typed_platform(p_restaurant, p_revision, p_id, p_payload);
    when 'typed_print' then perform nohut_private.apply_typed_print(p_restaurant, p_revision, p_id, p_payload);
    when 'typed_order' then perform nohut_private.apply_typed_order(p_restaurant, p_revision, p_id, p_payload);
    when 'shifts' then perform nohut_private.apply_shift_projection(p_restaurant, p_revision, p_payload);
    when 'timesheetWeeks' then perform nohut_private.apply_timesheet_projection(p_restaurant, p_revision, p_payload);
    when 'shiftPlans' then perform nohut_private.apply_plan_projection(p_restaurant, p_revision, p_payload);
    when 'order_archive_marker' then null;
    else raise exception 'unsupported snapshot entity' using errcode = '22023';
  end case;
end $$;

-- Manifest: {snapshot_revision, snapshot_seq, schema_version, counts{type:n}}
create function nohut_private.first_sync_begin(p_token text, p_manifest jsonb, p_manifest_sha256 text, p_backup_sha256 text)
returns jsonb language plpgsql security invoker set search_path = pg_catalog, nohut_private as $$
declare a nohut_private.windows_agents%rowtype; mid uuid := gen_random_uuid();
begin
  a := nohut_private.authenticate_windows_agent(p_token);
  if p_backup_sha256 is null or p_backup_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'verified backup fingerprint required' using errcode = '22023';
  end if;
  if exists (select 1 from nohut_private.sync_migrations x where x.restaurant_id = a.restaurant_id
             and x.authority_epoch = a.authority_epoch and x.status = 'active') then
    raise exception 'first synchronization already completed' using errcode = '42501';
  end if;
  if jsonb_typeof(p_manifest) is distinct from 'object'
     or jsonb_typeof(p_manifest->'counts') is distinct from 'object'
     or (p_manifest->>'snapshot_revision') !~ '^[0-9]{1,15}$' or (p_manifest->>'snapshot_seq') !~ '^[0-9]{1,15}$'
     or (p_manifest->>'schema_version') !~ '^[1-9][0-9]{0,5}$'
     or octet_length(p_manifest::text) > 65536
     or exists (select 1 from jsonb_each(p_manifest->'counts') c
                where c.value::text !~ '^[0-9]{1,9}$' or c.key !~ '^[A-Za-z_]{1,40}$') then
    raise exception 'invalid manifest' using errcode = '22023';
  end if;
  if p_manifest_sha256 is distinct from encode(sha256(convert_to(nohut_private.canonical_command_json(p_manifest), 'UTF8')), 'hex') then
    raise exception 'manifest fingerprint mismatch' using errcode = '22023';
  end if;
  -- One unfinished migration per epoch (partial unique index) → a second
  -- concurrent begin fails with unique_violation instead of racing.
  begin
    insert into nohut_private.sync_migrations(restaurant_id, migration_id, authority_epoch, snapshot_revision, snapshot_seq, schema_version, manifest_sha256, status)
      values (a.restaurant_id, mid, a.authority_epoch, (p_manifest->>'snapshot_revision')::bigint, (p_manifest->>'snapshot_seq')::bigint,
              (p_manifest->>'schema_version')::integer, p_manifest_sha256, 'backup_verified');
  exception when unique_violation then
    raise exception 'a migration is already in progress' using errcode = '42501';
  end;
  insert into nohut_private.first_sync_manifests(restaurant_id, migration_id, manifest, backup_sha256)
    values (a.restaurant_id, mid, p_manifest, p_backup_sha256);
  insert into nohut_private.security_audit(restaurant_id, actor_user_id, action, detail)
    values (a.restaurant_id, null, 'first_sync_started', jsonb_build_object('migration', mid, 'agent', a.agent_id));
  return jsonb_build_object('status', 'backup_verified', 'migration_id', mid);
end $$;

-- One batch = up to 500 entities. Idempotent by batch id + content hash.
create function nohut_private.first_sync_stage(p_token text, p_migration uuid, p_batch uuid, p_category text, p_events jsonb, p_batch_sha256 text)
returns jsonb language plpgsql security invoker set search_path = pg_catalog, nohut_private as $$
declare a nohut_private.windows_agents%rowtype; m nohut_private.sync_migrations%rowtype; old nohut_private.migration_batches%rowtype;
  n integer; r integer;
begin
  a := nohut_private.authenticate_windows_agent(p_token);
  select * into m from nohut_private.sync_migrations x where x.restaurant_id = a.restaurant_id
    and x.authority_epoch = a.authority_epoch and x.migration_id = p_migration for update;
  if not found then raise exception 'unknown migration' using errcode = '42501'; end if;
  if jsonb_typeof(p_events) is distinct from 'array' or jsonb_array_length(p_events) not between 1 and 500
     or octet_length(p_events::text) > 4000000 or p_category !~ '^[A-Za-z0-9_.-]{1,64}$' then
    raise exception 'invalid batch' using errcode = '22023';
  end if;
  if p_batch_sha256 is distinct from encode(sha256(convert_to(nohut_private.canonical_command_json(p_events), 'UTF8')), 'hex') then
    raise exception 'batch fingerprint mismatch' using errcode = '22023';
  end if;
  n := jsonb_array_length(p_events);
  select * into old from nohut_private.migration_batches b where b.restaurant_id = a.restaurant_id
    and b.migration_id = p_migration and b.batch_id = p_batch;
  if found then
    if old.body_sha256 <> p_batch_sha256 or old.item_count <> n then
      return jsonb_build_object('status', 'conflict');
    end if;
    return jsonb_build_object('status', 'duplicate');
  end if;
  if m.status not in ('backup_verified', 'uploading') then
    raise exception 'migration not accepting batches' using errcode = '42501';
  end if;
  if exists (select 1 from jsonb_array_elements(p_events) e where jsonb_typeof(e.value) <> 'object'
             or jsonb_typeof(e.value->'payload') not in ('object', 'array')
             or nohut_private.snapshot_event_rank(e.value->>'entity_type', e.value->>'entity_id') is null) then
    raise exception 'unsupported snapshot entity' using errcode = '22023';
  end if;
  insert into nohut_private.migration_batches(restaurant_id, migration_id, batch_id, category, item_count, body_sha256)
    values (a.restaurant_id, p_migration, p_batch, p_category, n, p_batch_sha256);
  begin
    insert into nohut_private.first_sync_staging(restaurant_id, migration_id, batch_id, ordinal, entity_type, entity_id, rank, payload)
      select a.restaurant_id, p_migration, p_batch, (x.ord - 1)::integer, x.value->>'entity_type', x.value->>'entity_id',
             nohut_private.snapshot_event_rank(x.value->>'entity_type', x.value->>'entity_id'), x.value->'payload'
      from jsonb_array_elements(p_events) with ordinality x(value, ord);
  exception when unique_violation then
    raise exception 'entity staged twice in one snapshot' using errcode = '22023';
  end;
  update nohut_private.sync_migrations set status = 'uploading' where restaurant_id = a.restaurant_id and migration_id = p_migration;
  return jsonb_build_object('status', 'staged', 'events', n);
end $$;

-- Verify staging against the manifest, both directions.
create function nohut_private.first_sync_finish_upload(p_token text, p_migration uuid)
returns jsonb language plpgsql security invoker set search_path = pg_catalog, nohut_private as $$
declare a nohut_private.windows_agents%rowtype; m nohut_private.sync_migrations%rowtype; mf jsonb; diff jsonb;
begin
  a := nohut_private.authenticate_windows_agent(p_token);
  select * into m from nohut_private.sync_migrations x where x.restaurant_id = a.restaurant_id
    and x.authority_epoch = a.authority_epoch and x.migration_id = p_migration for update;
  if not found then raise exception 'unknown migration' using errcode = '42501'; end if;
  if m.status = 'verified_pending_activation' then return jsonb_build_object('status', 'verified'); end if;
  if m.status not in ('backup_verified', 'uploading') then
    raise exception 'migration not uploading' using errcode = '42501';
  end if;
  select f.manifest into mf from nohut_private.first_sync_manifests f where f.restaurant_id = a.restaurant_id and f.migration_id = p_migration;
  update nohut_private.sync_migrations set status = 'verifying' where restaurant_id = a.restaurant_id and migration_id = p_migration;
  select coalesce(jsonb_object_agg(k, jsonb_build_object('manifest', want, 'staged', have)), '{}'::jsonb) into diff
  from (
    select coalesce(w.key, h.entity_type) as k, coalesce((w.value)::integer, 0) as want, coalesce(h.n, 0) as have
    from jsonb_each(mf->'counts') w
    full join (select s.entity_type, count(*)::integer n from nohut_private.first_sync_staging s
               where s.restaurant_id = a.restaurant_id and s.migration_id = p_migration group by s.entity_type) h
      on h.entity_type = w.key
  ) q where want <> have;
  if diff <> '{}'::jsonb then
    update nohut_private.sync_migrations set status = 'failed' where restaurant_id = a.restaurant_id and migration_id = p_migration;
    return jsonb_build_object('status', 'failed', 'mismatch', diff);
  end if;
  update nohut_private.sync_migrations set status = 'verified_pending_activation' where restaurant_id = a.restaurant_id and migration_id = p_migration;
  return jsonb_build_object('status', 'verified');
end $$;

-- Applies at most p_limit staged entities per call; resumable. Runs only
-- after verification succeeded.
create function nohut_private.first_sync_activate(p_token text, p_migration uuid, p_limit integer)
returns jsonb language plpgsql security invoker set search_path = pg_catalog, nohut_private as $$
declare a nohut_private.windows_agents%rowtype; m nohut_private.sync_migrations%rowtype;
  s record; applied integer := 0; remaining integer; lim integer := least(greatest(coalesce(p_limit, 200), 1), 1000);
begin
  a := nohut_private.authenticate_windows_agent(p_token);
  select * into m from nohut_private.sync_migrations x where x.restaurant_id = a.restaurant_id
    and x.authority_epoch = a.authority_epoch and x.migration_id = p_migration for update;
  if not found then raise exception 'unknown migration' using errcode = '42501'; end if;
  if m.status = 'active' then return jsonb_build_object('status', 'active', 'remaining', 0); end if;
  if m.status = 'verified_pending_activation' then
    update nohut_private.sync_migrations set status = 'catching_up' where restaurant_id = a.restaurant_id and migration_id = p_migration;
  elsif m.status <> 'catching_up' then
    raise exception 'migration not ready for activation' using errcode = '42501';
  end if;
  for s in select * from nohut_private.first_sync_staging t where t.restaurant_id = a.restaurant_id
      and t.migration_id = p_migration and t.applied_at is null order by t.rank, t.batch_id, t.ordinal limit lim for update loop
    perform nohut_private.apply_snapshot_event(a.restaurant_id, m.snapshot_revision, s.entity_type, s.entity_id, s.payload);
    update nohut_private.first_sync_staging t set applied_at = clock_timestamp()
      where t.restaurant_id = s.restaurant_id and t.migration_id = s.migration_id and t.batch_id = s.batch_id and t.ordinal = s.ordinal;
    applied := applied + 1;
  end loop;
  select count(*) into remaining from nohut_private.first_sync_staging t where t.restaurant_id = a.restaurant_id
    and t.migration_id = p_migration and t.applied_at is null;
  if remaining > 0 then
    return jsonb_build_object('status', 'applying', 'applied', applied, 'remaining', remaining);
  end if;
  insert into nohut_private.sync_checkpoints(restaurant_id, authority_epoch, last_acked_seq, last_acked_revision)
    values (a.restaurant_id, a.authority_epoch, m.snapshot_seq, m.snapshot_revision)
    on conflict (restaurant_id, authority_epoch) do update
      set last_acked_seq = excluded.last_acked_seq, last_acked_revision = excluded.last_acked_revision, updated_at = clock_timestamp()
      where nohut_private.sync_checkpoints.last_acked_seq = 0 and nohut_private.sync_checkpoints.last_acked_revision = 0;
  if not found then raise exception 'checkpoint already advanced' using errcode = '42501'; end if;
  update nohut_private.sync_migrations set status = 'active' where restaurant_id = a.restaurant_id and migration_id = p_migration;
  insert into nohut_private.security_audit(restaurant_id, actor_user_id, action, detail)
    values (a.restaurant_id, null, 'first_sync_activated', jsonb_build_object('migration', p_migration, 'agent', a.agent_id));
  return jsonb_build_object('status', 'active', 'applied', applied, 'remaining', 0,
    'acked_through_seq', m.snapshot_seq, 'acked_through_revision', m.snapshot_revision);
end $$;

-- Before any live row was written: staging is discarded, nothing else.
-- During apply the live tables are already touched: mark failed (owner
-- recovery), never pretend it was a clean abort.
create function nohut_private.first_sync_abort(p_token text, p_migration uuid)
returns jsonb language plpgsql security invoker set search_path = pg_catalog, nohut_private as $$
declare a nohut_private.windows_agents%rowtype; m nohut_private.sync_migrations%rowtype;
begin
  a := nohut_private.authenticate_windows_agent(p_token);
  select * into m from nohut_private.sync_migrations x where x.restaurant_id = a.restaurant_id
    and x.authority_epoch = a.authority_epoch and x.migration_id = p_migration for update;
  if not found then raise exception 'unknown migration' using errcode = '42501'; end if;
  if m.status in ('active', 'failed', 'safely_aborted') then return jsonb_build_object('status', m.status); end if;
  if m.status = 'catching_up' then
    update nohut_private.sync_migrations set status = 'failed' where restaurant_id = a.restaurant_id and migration_id = p_migration;
    return jsonb_build_object('status', 'failed', 'note', 'live tables partly applied; owner recovery required');
  end if;
  delete from nohut_private.first_sync_staging where restaurant_id = a.restaurant_id and migration_id = p_migration;
  update nohut_private.sync_migrations set status = 'safely_aborted' where restaurant_id = a.restaurant_id and migration_id = p_migration;
  return jsonb_build_object('status', 'safely_aborted');
end $$;

create function nohut_private.first_sync_status(p_token text)
returns jsonb language plpgsql stable security invoker set search_path = pg_catalog, nohut_private as $$
declare a nohut_private.windows_agents%rowtype; m nohut_private.sync_migrations%rowtype;
begin
  a := nohut_private.authenticate_windows_agent(p_token);
  select * into m from nohut_private.sync_migrations x where x.restaurant_id = a.restaurant_id and x.authority_epoch = a.authority_epoch
    order by case when x.status not in ('active', 'failed', 'safely_aborted') then 0 when x.status = 'active' then 1 else 2 end,
             x.created_at desc limit 1;
  if not found then return jsonb_build_object('status', 'none'); end if;
  return jsonb_build_object('status', m.status, 'migration_id', m.migration_id,
    'snapshot_revision', m.snapshot_revision, 'snapshot_seq', m.snapshot_seq,
    'staged', (select count(*) from nohut_private.first_sync_staging t where t.restaurant_id = m.restaurant_id and t.migration_id = m.migration_id),
    'unapplied', (select count(*) from nohut_private.first_sync_staging t where t.restaurant_id = m.restaurant_id and t.migration_id = m.migration_id and t.applied_at is null));
end $$;

-- Public surface -----------------------------------------------------------
create function public.nohut_agent_first_sync_begin(p_token text, p_manifest jsonb, p_manifest_sha256 text, p_backup_sha256 text)
returns jsonb language sql security definer set search_path = '' as $$ select nohut_private.first_sync_begin(p_token, p_manifest, p_manifest_sha256, p_backup_sha256) $$;
create function public.nohut_agent_first_sync_stage(p_token text, p_migration uuid, p_batch uuid, p_category text, p_events jsonb, p_batch_sha256 text)
returns jsonb language sql security definer set search_path = '' as $$ select nohut_private.first_sync_stage(p_token, p_migration, p_batch, p_category, p_events, p_batch_sha256) $$;
create function public.nohut_agent_first_sync_finish(p_token text, p_migration uuid)
returns jsonb language sql security definer set search_path = '' as $$ select nohut_private.first_sync_finish_upload(p_token, p_migration) $$;
create function public.nohut_agent_first_sync_activate(p_token text, p_migration uuid, p_limit integer)
returns jsonb language sql security definer set search_path = '' as $$ select nohut_private.first_sync_activate(p_token, p_migration, p_limit) $$;
create function public.nohut_agent_first_sync_abort(p_token text, p_migration uuid)
returns jsonb language sql security definer set search_path = '' as $$ select nohut_private.first_sync_abort(p_token, p_migration) $$;
create function public.nohut_agent_first_sync_status(p_token text)
returns jsonb language sql security definer set search_path = '' as $$ select nohut_private.first_sync_status(p_token) $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure as signature from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname like 'nohut\_agent\_first\_sync\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f.signature);
    execute format('grant execute on function %s to anon, authenticated', f.signature);
  end loop;
  for f in select p.oid::regprocedure as signature from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'nohut_private' and p.proname in ('snapshot_event_rank', 'apply_snapshot_event',
      'first_sync_begin', 'first_sync_stage', 'first_sync_finish_upload', 'first_sync_activate', 'first_sync_abort', 'first_sync_status') loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f.signature);
  end loop;
end $$;
commit;
