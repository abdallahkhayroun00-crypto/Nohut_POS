-- QA-31 Scale Hardening: Bounded Chunked Promotion for Large Initial Syncs (10,000+ orders / 50,000+ items).
-- Preserves 100% backward compatibility with PR #51's 5 initial-sync RPC signatures while adding
-- public.nohut_agent_promote_initial_sync_chunk so large restaurants never exceed PostgREST/HTTP
-- or statement timeouts during initial snapshot activation.
begin;

alter table nohut_private.migration_staged_batches
  add column if not exists promoted_at timestamptz;

alter table nohut_private.sync_migrations
  add column if not exists projections_cleared_at timestamptz;

-- Single shared event applier used by both chunked promotion and single-call activation
create or replace function nohut_private.apply_initial_sync_event(
  p_restaurant uuid,
  p_rev bigint,
  p_ev jsonb
) returns void language plpgsql security invoker set search_path = '' as $$
begin
  case p_ev->>'entity_type'
    when 'employees' then perform nohut_private.apply_employee_projection(p_restaurant, p_rev, p_ev->'payload');
    when 'typed_catalog' then perform nohut_private.apply_typed_projection(p_restaurant, p_rev, p_ev->>'entity_id', p_ev->'payload');
    when 'typed_finance' then perform nohut_private.apply_typed_finance(p_restaurant, p_rev, p_ev->'payload');
    when 'typed_ledger' then perform nohut_private.apply_typed_ledger(p_restaurant, p_rev, p_ev->>'entity_id', p_ev->'payload');
    when 'typed_platform' then perform nohut_private.apply_typed_platform(p_restaurant, p_rev, p_ev->>'entity_id', p_ev->'payload');
    when 'typed_print' then perform nohut_private.apply_typed_print(p_restaurant, p_rev, p_ev->>'entity_id', p_ev->'payload');
    when 'typed_order' then perform nohut_private.apply_typed_order(p_restaurant, p_rev, p_ev->>'entity_id', p_ev->'payload');
    when 'shifts' then perform nohut_private.apply_shift_projection(p_restaurant, p_rev, p_ev->'payload');
    when 'timesheetWeeks' then perform nohut_private.apply_timesheet_projection(p_restaurant, p_rev, p_ev->'payload');
    when 'shiftPlans' then
      perform nohut_private.apply_plan_projection(p_restaurant, p_rev, p_ev->'payload');
      perform nohut_private.record_projection_watermark(p_restaurant, 'shift_plans', p_rev, clock_timestamp());
    when 'workforceSummaries' then perform nohut_private.apply_workforce_summary_projection(p_restaurant, p_rev, p_ev->'payload');
    when 'qrMenuState' then perform nohut_private.apply_qr_menu_projection(p_restaurant, p_rev, p_ev->'payload');
    when 'dailyReports' then perform nohut_private.apply_daily_report_projection(p_restaurant, p_rev, p_ev->'payload');
    when 'notifications' then perform nohut_private.apply_notifications_projection(p_restaurant, p_rev, p_ev->'payload');
    else null;
  end case;
end $$;

-- Additive chunked promotion RPC for large snapshots (10,000+ orders / 50,000+ items)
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
revoke all on function public.nohut_agent_promote_initial_sync_chunk(text, uuid, integer, text, integer) from public, anon, authenticated, service_role;
grant execute on function public.nohut_agent_promote_initial_sync_chunk(text, uuid, integer, text, integer) to anon, authenticated;

-- Update activate_initial_sync: skips already-promoted batches (O(1) activation after chunked promotion)
-- while remaining 100% backward-compatible for single-call activation on smaller snapshots.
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

commit;
