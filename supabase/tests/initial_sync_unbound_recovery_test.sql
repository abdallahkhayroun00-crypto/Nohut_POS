-- Synthetic SQL test: nohut_agent_recover_unbound_initial_sync (PR #96).
begin;

do $$
declare
  r1 uuid := 'd1000000-0000-4000-8000-000000000001';
  ep1 uuid := 'd1000000-0000-4000-8000-000000000011';
  mig1 uuid := 'd1000000-0000-4000-8000-000000000021';
  mig2 uuid := 'd1000000-0000-4000-8000-000000000022';
  mig3 uuid := 'd1000000-0000-4000-8000-000000000023';
  b1 uuid := '00000000-0000-4000-8000-0000000000d1';
  tok text := repeat('8', 64);
  local_ep text := repeat('a', 32);
  ev1 jsonb := jsonb_build_array(
    jsonb_build_object('entity_type', 'employees', 'entity_id', 'core', 'payload', jsonb_build_array(
      jsonb_build_object('id', 1, 'name', 'Recovery Owner', 'active', true, 'payrollEligible', false)
    ))
  );
  h1 text;
  manifest text;
  res jsonb;
  failed boolean;
begin
  h1 := encode(sha256(convert_to(nohut_private.canonical_command_json(ev1), 'UTF8')), 'hex');
  manifest := encode(sha256(convert_to('employees:' || b1::text || ':1:' || h1, 'UTF8')), 'hex');

  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.windows_agents(agent_id, restaurant_id, authority_epoch, windows_device_id, token_sha256, expires_at)
  values (gen_random_uuid(), r1, ep1, gen_random_uuid(), sha256(convert_to(tok, 'UTF8')), clock_timestamp() + interval '1 day');

  -- The owner's shape: begun, nothing uploaded.
  res := public.nohut_agent_begin_initial_sync(tok, mig1, 10, 7, manifest, true);
  assert res->>'status' = 'accepted';

  -- Wrong identity (seq) is refused and changes nothing.
  failed := false;
  begin
    perform public.nohut_agent_recover_unbound_initial_sync(tok, mig1, 10, 8, manifest, local_ep);
  exception when insufficient_privilege then failed := true; end;
  assert failed, 'identity mismatch must be refused';

  -- Local epoch equal to the cloud epoch: not applicable.
  failed := false;
  begin
    perform public.nohut_agent_recover_unbound_initial_sync(tok, mig1, 10, 7, manifest, replace(ep1::text, '-', ''));
  exception when insufficient_privilege then failed := true; end;
  assert failed, 'matching epoch must be refused';
  assert (select status from nohut_private.sync_migrations where migration_id = mig1) = 'uploading';

  -- Recovery, then an idempotent repeat (lost response).
  res := public.nohut_agent_recover_unbound_initial_sync(tok, mig1, 10, 7, manifest, local_ep);
  assert res->>'status' = 'recovered', res::text;
  assert (select status || ':' || abort_reason from nohut_private.sync_migrations where migration_id = mig1)
    = 'safely_aborted:unbound_local_epoch';
  res := public.nohut_agent_recover_unbound_initial_sync(tok, mig1, 10, 7, manifest, local_ep);
  assert res->>'status' = 'already_recovered', res::text;
  assert (select count(*) from nohut_private.security_audit
           where restaurant_id = r1 and action = 'initial_sync_unbound_recovered') = 1;

  -- Unknown migration: not_found.
  res := public.nohut_agent_recover_unbound_initial_sync(tok, mig3, 10, 7, manifest, local_ep);
  assert res->>'status' = 'not_found';

  -- A migration with an uploaded (committed + staged) batch is refused.
  res := public.nohut_agent_begin_initial_sync(tok, mig2, 11, 8, manifest, true);
  assert res->>'status' = 'accepted';
  res := public.nohut_agent_upload_snapshot_batch(tok, mig2, b1, 'employees', 1, h1, ev1);
  assert res->>'status' = 'accepted';
  failed := false;
  begin
    perform public.nohut_agent_recover_unbound_initial_sync(tok, mig2, 11, 8, manifest, local_ep);
  exception when insufficient_privilege then failed := true; end;
  assert failed, 'uploaded batches must be refused';

  -- Staged rows cannot exist without a committed row (FK on delete cascade),
  -- so an empty committed list also proves an empty staging area.
  delete from nohut_private.migration_batches where migration_id = mig2;
  assert (select count(*) from nohut_private.migration_staged_batches where migration_id = mig2) = 0;
  failed := false;
  begin
    insert into nohut_private.migration_staged_batches(restaurant_id, migration_id, batch_id, events)
    values (r1, mig2, b1, ev1);
  exception when foreign_key_violation then failed := true; end;
  assert failed, 'staged-only rows are impossible by schema';

  -- Partially promoted (projections cleared) is refused.
  update nohut_private.sync_migrations set projections_cleared_at = clock_timestamp() where migration_id = mig2;
  failed := false;
  begin
    perform public.nohut_agent_recover_unbound_initial_sync(tok, mig2, 11, 8, manifest, local_ep);
  exception when insufficient_privilege then failed := true; end;
  assert failed, 'cleared projections must be refused';
  update nohut_private.sync_migrations set projections_cleared_at = null where migration_id = mig2;

  -- Any checkpoint for the epoch is refused, also for unknown migrations.
  insert into nohut_private.sync_checkpoints(restaurant_id, authority_epoch) values (r1, ep1);
  failed := false;
  begin
    perform public.nohut_agent_recover_unbound_initial_sync(tok, mig3, 10, 7, manifest, local_ep);
  exception when insufficient_privilege then failed := true; end;
  assert failed, 'checkpoint must be refused';
  assert (select status from nohut_private.sync_migrations where migration_id = mig2) = 'uploading';
end $$;

rollback;
