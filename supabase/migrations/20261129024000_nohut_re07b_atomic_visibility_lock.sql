-- RE-07B Canonical Concurrency Fix (requested by Codex in PR #58 / #46 comments 7254939200 & 7254949593):
-- Serializes authenticated generation reads against initial/resync promotion, activation, and abort
-- using a per-restaurant transaction-scoped advisory lock:
--   * Readers acquire pg_advisory_xact_lock_shared (zero reader-reader contention).
--   * Writers (promote_chunk, activate, abort) acquire pg_advisory_xact_lock (exclusive).
-- Guarantees a reader that passed the visibility gate always reads one complete, consistent generation
-- and can NEVER interleave with a concurrent chunked promotion/clear/abort under READ COMMITTED.
begin;

create or replace function nohut_private.projection_visibility_lock_key(p_restaurant uuid)
returns bigint language sql immutable set search_path = '' as $$
  select ('x' || left(md5('nohut_proj_vis:' || p_restaurant::text), 16))::bit(64)::bigint;
$$;

create or replace function nohut_private.is_projection_snapshot_visible(p_restaurant uuid)
returns boolean language plpgsql volatile security invoker set search_path = '' as $$
begin
  perform pg_catalog.pg_advisory_xact_lock_shared(
    nohut_private.projection_visibility_lock_key(p_restaurant)
  );
  return not exists (
    select 1
      from nohut_private.sync_migrations m
     where m.restaurant_id = p_restaurant
       and m.projections_cleared_at is not null
       and m.status in ('uploading', 'catching_up', 'verifying', 'verified_pending_activation')
  )
  and (
    not exists (select 1 from nohut_private.sync_migrations m where m.restaurant_id = p_restaurant)
    or exists (
      select 1
        from nohut_private.sync_migrations m
       where m.restaurant_id = p_restaurant
         and m.status = 'active'
    )
  );
end $$;

create or replace function public.nohut_agent_promote_initial_sync_chunk(
  p_token text,
  p_migration_id uuid,
  p_expected_batches integer,
  p_expected_manifest_sha256 text,
  p_max_batches integer default 5
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a nohut_private.windows_agents;
  m nohut_private.sync_migrations;
  committed_cnt integer;
  calc_manifest text;
  batch_rec record;
  ev jsonb;
  rev bigint;
  promoted_now integer := 0;
  promoted_total integer := 0;
  remaining_cnt integer := 0;
begin
  a := nohut_private.authenticate_windows_agent(p_token);
  perform pg_catalog.pg_advisory_xact_lock(nohut_private.projection_visibility_lock_key(a.restaurant_id));

  if p_migration_id is null
     or p_expected_batches is null or p_expected_batches < 0
     or p_expected_manifest_sha256 is null or p_expected_manifest_sha256 !~ '^[0-9a-f]{64}$'
     or p_max_batches is null or p_max_batches < 1 or p_max_batches > 25 then
    raise exception 'invalid promotion chunk parameters' using errcode = '22023';
  end if;

  select * into m from nohut_private.sync_migrations sm
   where sm.restaurant_id = a.restaurant_id and sm.migration_id = p_migration_id
     and sm.authority_epoch = a.authority_epoch for update;
  if not found then
    raise exception 'migration not found' using errcode = '42501';
  end if;
  if m.manifest_sha256 is distinct from p_expected_manifest_sha256 then
    raise exception 'manifest mismatch' using errcode = '22023';
  end if;
  if m.status = 'active' then
    return jsonb_build_object(
      'status', 'already_active',
      'migration_status', 'active',
      'promoted_this_call', 0,
      'promoted_total', p_expected_batches,
      'remaining_batches', 0
    );
  end if;
  if m.status not in ('uploading', 'catching_up', 'verifying', 'verified_pending_activation') then
    raise exception 'migration cannot be promoted from status %', m.status using errcode = '42501';
  end if;

  select count(*) into committed_cnt from nohut_private.migration_batches b
   where b.restaurant_id = a.restaurant_id and b.migration_id = p_migration_id;
  if committed_cnt is distinct from p_expected_batches then
    raise exception 'incomplete_batches: expected %, got %', p_expected_batches, committed_cnt using errcode = '22023';
  end if;

  calc_manifest := nohut_private.compute_migration_manifest_sha256(a.restaurant_id, p_migration_id);
  if calc_manifest is distinct from m.manifest_sha256 then
    raise exception 'manifest verification failed: computed % expected %', calc_manifest, m.manifest_sha256
      using errcode = '22023';
  end if;

  if m.projections_cleared_at is null then
    perform nohut_private.clear_restaurant_projections(a.restaurant_id);
    update nohut_private.sync_migrations
       set projections_cleared_at = clock_timestamp(),
           status = 'verifying'
     where restaurant_id = a.restaurant_id and migration_id = p_migration_id;
  end if;

  rev := greatest(m.snapshot_revision, 1);

  for batch_rec in
    select sb.batch_id, sb.events
      from nohut_private.migration_staged_batches sb
      join nohut_private.migration_batches mb
        on mb.restaurant_id = sb.restaurant_id
       and mb.migration_id = sb.migration_id
       and mb.batch_id = sb.batch_id
     where sb.restaurant_id = a.restaurant_id
       and sb.migration_id = p_migration_id
       and sb.promoted_at is null
     order by case mb.category
       when 'employees' then 0 when 'typed_catalog' then 10 when 'shiftPlans' then 15 when 'shifts' then 20
       when 'timesheetWeeks' then 25 when 'typed_order' then 30 when 'typed_platform' then 40 when 'typed_print' then 50
       when 'typed_finance' then 60 when 'typed_ledger' then 70 when 'workforceSummaries' then 80
       when 'qrMenuState' then 85 when 'dailyReports' then 88 when 'notifications' then 89 else 90 end,
       sb.batch_id::text
     limit p_max_batches
  loop
    for ev in select value from jsonb_array_elements(batch_rec.events) loop
      perform nohut_private.apply_initial_sync_event(a.restaurant_id, rev, ev);
    end loop;

    update nohut_private.migration_staged_batches
       set promoted_at = clock_timestamp()
     where restaurant_id = a.restaurant_id
       and migration_id = p_migration_id
       and batch_id = batch_rec.batch_id;

    promoted_now := promoted_now + 1;
  end loop;

  select count(*) filter (where promoted_at is not null),
         count(*) filter (where promoted_at is null)
    into promoted_total, remaining_cnt
    from nohut_private.migration_staged_batches
   where restaurant_id = a.restaurant_id and migration_id = p_migration_id;

  return jsonb_build_object(
    'status', case when remaining_cnt = 0 then 'ready_to_activate' else 'in_progress' end,
    'migration_status', 'verifying',
    'promoted_this_call', promoted_now,
    'promoted_total', promoted_total,
    'remaining_batches', remaining_cnt
  );
end $$;

create or replace function public.nohut_agent_activate_initial_sync(
  p_token text,
  p_migration_id uuid,
  p_expected_batches integer,
  p_expected_manifest_sha256 text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a nohut_private.windows_agents;
  m nohut_private.sync_migrations;
  committed_cnt integer;
  calc_manifest text;
  ev jsonb;
  rev bigint;
begin
  perform set_config('statement_timeout', '120000', true);
  a := nohut_private.authenticate_windows_agent(p_token);
  perform pg_catalog.pg_advisory_xact_lock(nohut_private.projection_visibility_lock_key(a.restaurant_id));

  if p_migration_id is null
     or p_expected_batches is null or p_expected_batches < 0
     or p_expected_manifest_sha256 is null or p_expected_manifest_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid activation parameters' using errcode = '22023';
  end if;

  select * into m from nohut_private.sync_migrations sm
   where sm.restaurant_id = a.restaurant_id and sm.migration_id = p_migration_id
     and sm.authority_epoch = a.authority_epoch for update;
  if not found then
    raise exception 'migration not found' using errcode = '42501';
  end if;
  if m.manifest_sha256 is distinct from p_expected_manifest_sha256 then
    raise exception 'manifest mismatch' using errcode = '22023';
  end if;
  if m.status = 'active' then
    return jsonb_build_object(
      'status', 'duplicate', 'migration_status', 'active',
      'snapshot_seq', m.snapshot_seq, 'snapshot_revision', m.snapshot_revision
    );
  end if;
  if m.status not in ('uploading', 'catching_up', 'verifying', 'verified_pending_activation') then
    raise exception 'migration cannot be activated from status %', m.status using errcode = '42501';
  end if;

  select count(*) into committed_cnt from nohut_private.migration_batches b
   where b.restaurant_id = a.restaurant_id and b.migration_id = p_migration_id;
  if committed_cnt is distinct from p_expected_batches then
    raise exception 'incomplete_batches: expected %, got %', p_expected_batches, committed_cnt using errcode = '22023';
  end if;

  calc_manifest := nohut_private.compute_migration_manifest_sha256(a.restaurant_id, p_migration_id);
  if calc_manifest is distinct from m.manifest_sha256 then
    raise exception 'manifest verification failed: computed % expected %', calc_manifest, m.manifest_sha256
      using errcode = '22023';
  end if;

  if m.projections_cleared_at is null then
    perform nohut_private.clear_restaurant_projections(a.restaurant_id);
  end if;

  rev := greatest(m.snapshot_revision, 1);
  for ev in
    select e.value
      from nohut_private.migration_staged_batches sb,
           lateral jsonb_array_elements(sb.events) with ordinality as e(value, ord)
     where sb.restaurant_id = a.restaurant_id
       and sb.migration_id = p_migration_id
       and sb.promoted_at is null
     order by case e.value->>'entity_type'
       when 'employees' then 0 when 'typed_catalog' then 10 when 'shiftPlans' then 15 when 'shifts' then 20
       when 'timesheetWeeks' then 25 when 'typed_order' then 30 when 'typed_platform' then 40 when 'typed_print' then 50
       when 'typed_finance' then 60 when 'typed_ledger' then 70 when 'workforceSummaries' then 80
       when 'qrMenuState' then 85 when 'dailyReports' then 88 when 'notifications' then 89 else 90 end,
       sb.batch_id::text, e.ord
  loop
    perform nohut_private.apply_initial_sync_event(a.restaurant_id, rev, ev);
  end loop;

  delete from nohut_private.migration_staged_batches
   where restaurant_id = a.restaurant_id and migration_id = p_migration_id;

  update nohut_private.sync_migrations set status = 'active'
   where restaurant_id = a.restaurant_id and migration_id = p_migration_id;

  insert into nohut_private.sync_checkpoints(
    restaurant_id, authority_epoch, last_acked_seq, last_acked_revision, updated_at
  ) values (
    a.restaurant_id, a.authority_epoch, m.snapshot_seq, m.snapshot_revision, clock_timestamp()
  )
  on conflict (restaurant_id, authority_epoch) do update set
    last_acked_seq = excluded.last_acked_seq,
    last_acked_revision = excluded.last_acked_revision,
    updated_at = clock_timestamp();

  return jsonb_build_object(
    'status', 'accepted',
    'migration_status', 'active',
    'authority_epoch', a.authority_epoch,
    'snapshot_seq', m.snapshot_seq,
    'snapshot_revision', m.snapshot_revision,
    'committed_batches', committed_cnt,
    'manifest_sha256', calc_manifest
  );
end $$;

create or replace function public.nohut_agent_abort_initial_sync(
  p_token text,
  p_migration_id uuid,
  p_reason text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a nohut_private.windows_agents;
  m nohut_private.sync_migrations;
  clean_reason text := left(coalesce(nullif(trim(p_reason), ''), 'aborted_by_windows'), 300);
  purged_cnt integer;
  cleared_partial boolean := false;
begin
  a := nohut_private.authenticate_windows_agent(p_token);
  perform pg_catalog.pg_advisory_xact_lock(nohut_private.projection_visibility_lock_key(a.restaurant_id));
  select * into m from nohut_private.sync_migrations sm
   where sm.restaurant_id = a.restaurant_id and sm.migration_id = p_migration_id
     and sm.authority_epoch = a.authority_epoch for update;
  if not found then
    raise exception 'migration not found' using errcode = '42501';
  end if;
  if m.status = 'active' then
    raise exception 'cannot abort active migration' using errcode = '42501';
  end if;

  if m.projections_cleared_at is not null then
    perform nohut_private.clear_restaurant_projections(a.restaurant_id);
    cleared_partial := true;
  end if;

  delete from nohut_private.migration_staged_batches
   where restaurant_id = a.restaurant_id and migration_id = p_migration_id;
  get diagnostics purged_cnt = row_count;

  update nohut_private.sync_migrations
     set status = 'safely_aborted',
         abort_reason = clean_reason,
         aborted_at = clock_timestamp()
   where restaurant_id = a.restaurant_id and migration_id = p_migration_id;

  insert into nohut_private.security_audit(restaurant_id, actor_user_id, action, detail)
  values (
    a.restaurant_id, null, 'initial_sync_aborted',
    jsonb_build_object(
      'migration_id', p_migration_id,
      'authority_epoch', a.authority_epoch,
      'reason', clean_reason,
      'purged_staged_batches', purged_cnt,
      'cleared_partial_projections', cleared_partial
    )
  );

  return jsonb_build_object(
    'status', 'safely_aborted',
    'migration_id', p_migration_id,
    'reason', clean_reason,
    'purged_staged_batches', purged_cnt,
    'cleared_partial_projections', cleared_partial
  );
end $$;

commit;
