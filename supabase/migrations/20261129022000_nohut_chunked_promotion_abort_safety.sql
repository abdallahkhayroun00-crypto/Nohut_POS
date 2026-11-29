-- QA-31C Partial-Promotion Safety Hardening:
-- Ensures nohut_agent_abort_initial_sync clears any partially promoted projections
-- if abort is called after nohut_agent_promote_initial_sync_chunk has begun,
-- guaranteeing ZERO half-promoted rows remain in live tables on abort.
begin;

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
