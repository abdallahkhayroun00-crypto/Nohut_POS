-- Guarded, atomic recovery for a first-sync migration that a Windows POS
-- began while its local plan carried a locally generated authority epoch the
-- cloud never issued (PR #95 / #96). The client cannot continue such a plan
-- and could not safely cancel it. This RPC retires the cloud row only when
-- nothing can be lost, checked under the same projection visibility lock and
-- row lock as promote/activate/abort, so the checks and the update are atomic:
--   * exact identity: migration id, authority epoch of the calling agent,
--     snapshot revision, snapshot seq, manifest;
--   * the caller's local epoch really differs from the cloud epoch;
--   * status 'uploading', projections never cleared, zero committed and zero
--     staged batches;
--   * no sync checkpoint for this epoch and no active migration.
-- It never purges data (there is none to purge) and never clears projections.
-- Idempotent: a repeat after a lost response returns 'already_recovered' for
-- the same identity. A migration the cloud does not know returns 'not_found'
-- only when the same no-checkpoint / no-active-migration rules hold.
begin;

create or replace function public.nohut_agent_recover_unbound_initial_sync(
  p_token text,
  p_migration_id uuid,
  p_snapshot_revision bigint,
  p_snapshot_seq bigint,
  p_manifest_sha256 text,
  p_local_authority_epoch text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a nohut_private.windows_agents;
  m nohut_private.sync_migrations;
  reason constant text := 'unbound_local_epoch';
  local_key text := lower(replace(coalesce(p_local_authority_epoch, ''), '-', ''));
begin
  a := nohut_private.authenticate_windows_agent(p_token);
  perform pg_catalog.pg_advisory_xact_lock(nohut_private.projection_visibility_lock_key(a.restaurant_id));

  if p_migration_id is null or p_snapshot_revision is null or p_snapshot_seq is null
     or coalesce(p_manifest_sha256, '') !~ '^[0-9a-f]{64}$' or local_key !~ '^[0-9a-f]{32}$' then
    raise exception 'invalid recovery request' using errcode = '22023';
  end if;
  if local_key = replace(a.authority_epoch::text, '-', '') then
    raise exception 'authority epoch matches; recovery not applicable' using errcode = '42501';
  end if;

  if exists (select 1 from nohut_private.sync_checkpoints c
              where c.restaurant_id = a.restaurant_id and c.authority_epoch = a.authority_epoch) then
    raise exception 'sync checkpoint exists; recovery refused' using errcode = '42501';
  end if;
  if exists (select 1 from nohut_private.sync_migrations x
              where x.restaurant_id = a.restaurant_id and x.status = 'active') then
    raise exception 'an active migration exists; recovery refused' using errcode = '42501';
  end if;

  select * into m from nohut_private.sync_migrations sm
   where sm.restaurant_id = a.restaurant_id and sm.migration_id = p_migration_id
   for update;
  if not found then
    return jsonb_build_object('status', 'not_found', 'migration_id', p_migration_id);
  end if;

  if m.authority_epoch <> a.authority_epoch or m.snapshot_revision <> p_snapshot_revision
     or m.snapshot_seq <> p_snapshot_seq or m.manifest_sha256 <> p_manifest_sha256 then
    raise exception 'migration identity mismatch' using errcode = '42501';
  end if;

  if m.status = 'safely_aborted' and m.abort_reason = reason then
    return jsonb_build_object('status', 'already_recovered', 'migration_id', p_migration_id);
  end if;
  if m.status <> 'uploading' or m.projections_cleared_at is not null then
    raise exception 'migration is not recoverable in status %', m.status using errcode = '42501';
  end if;
  if exists (select 1 from nohut_private.migration_batches b
              where b.restaurant_id = a.restaurant_id and b.migration_id = p_migration_id)
     or exists (select 1 from nohut_private.migration_staged_batches s
              where s.restaurant_id = a.restaurant_id and s.migration_id = p_migration_id) then
    raise exception 'migration has uploaded batches; recovery refused' using errcode = '42501';
  end if;

  update nohut_private.sync_migrations
     set status = 'safely_aborted', abort_reason = reason, aborted_at = clock_timestamp()
   where restaurant_id = a.restaurant_id and migration_id = p_migration_id;

  insert into nohut_private.security_audit(restaurant_id, actor_user_id, action, detail)
  values (a.restaurant_id, null, 'initial_sync_unbound_recovered', jsonb_build_object(
    'migration_id', p_migration_id, 'authority_epoch', a.authority_epoch,
    'snapshot_revision', p_snapshot_revision, 'snapshot_seq', p_snapshot_seq,
    'manifest_sha256', p_manifest_sha256));

  return jsonb_build_object('status', 'recovered', 'migration_id', p_migration_id);
end $$;

revoke all on function public.nohut_agent_recover_unbound_initial_sync(text, uuid, bigint, bigint, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.nohut_agent_recover_unbound_initial_sync(text, uuid, bigint, bigint, text, text)
  to anon, authenticated;

commit;
