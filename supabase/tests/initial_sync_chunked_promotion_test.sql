-- Synthetic SQL test for QA-31 Chunked Initial-Sync Promotion (nohut_agent_promote_initial_sync_chunk)
begin;

do $$
declare
  r1 uuid := 'c1000000-0000-4000-8000-000000000001';
  ep1 uuid := 'c1000000-0000-4000-8000-000000000011';
  mig1 uuid := 'c1000000-0000-4000-8000-000000000021';
  b1 uuid := '00000000-0000-4000-8000-000000000001';
  b2 uuid := '00000000-0000-4000-8000-000000000002';
  tok text := repeat('7', 64);
  ev1 jsonb := jsonb_build_array(
    jsonb_build_object('entity_type', 'employees', 'entity_id', 'core', 'payload', jsonb_build_array(
      jsonb_build_object('id', 1, 'name', 'Chunk Owner', 'active', true, 'payrollEligible', false)
    ))
  );
  ev2 jsonb := jsonb_build_array(
    jsonb_build_object('entity_type', 'qrMenuState', 'entity_id', 'core', 'payload', jsonb_build_object(
      'available', true, 'stamp', '0123456789abcdef', 'revision', 'rev-chunk-1', 'revisionLabel', 'rev-chunk',
      'offline', false, 'pendingPublish', false, 'link', 'ready',
      'changes', '[]'::jsonb, 'catalog', '{"categories":[],"products":[],"campaigns":[]}'::jsonb
    ))
  );
  h1 text;
  h2 text;
  manifest text;
  res jsonb;
begin
  h1 := encode(sha256(convert_to(nohut_private.canonical_command_json(ev1), 'UTF8')), 'hex');
  h2 := encode(sha256(convert_to(nohut_private.canonical_command_json(ev2), 'UTF8')), 'hex');
  manifest := encode(sha256(convert_to('employees:' || b1::text || ':1:' || h1 || E'\nqrMenuState:' || b2::text || ':1:' || h2, 'UTF8')), 'hex');

  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.windows_agents(agent_id, restaurant_id, authority_epoch, windows_device_id, token_sha256, expires_at)
  values (gen_random_uuid(), r1, ep1, gen_random_uuid(), sha256(convert_to(tok, 'UTF8')), clock_timestamp() + interval '1 day');

  res := public.nohut_agent_begin_initial_sync(tok, mig1, 10, 10, manifest, true);
  assert res->>'status' = 'accepted';

  res := public.nohut_agent_upload_snapshot_batch(tok, mig1, b1, 'employees', 1, h1, ev1);
  assert res->>'status' = 'accepted';
  res := public.nohut_agent_upload_snapshot_batch(tok, mig1, b2, 'qrMenuState', 1, h2, ev2);
  assert res->>'status' = 'accepted';

  -- Promote 1 batch at a time
  res := public.nohut_agent_promote_initial_sync_chunk(tok, mig1, 2, manifest, 1);
  assert res->>'status' = 'in_progress' and (res->>'promoted_this_call')::int = 1 and (res->>'remaining_batches')::int = 1;

  res := public.nohut_agent_promote_initial_sync_chunk(tok, mig1, 2, manifest, 1);
  assert res->>'status' = 'ready_to_activate' and (res->>'promoted_this_call')::int = 1 and (res->>'remaining_batches')::int = 0;

  -- Final activation completes cleanly in O(1)
  res := public.nohut_agent_activate_initial_sync(tok, mig1, 2, manifest);
  assert res->>'migration_status' = 'active';
  assert (select count(*) from nohut_private.employees where restaurant_id = r1) = 1;
  assert (select count(*) from nohut_private.migration_staged_batches where restaurant_id = r1) = 0;

  -- Idempotent repeat chunk call after active
  res := public.nohut_agent_promote_initial_sync_chunk(tok, mig1, 2, manifest, 1);
  assert res->>'status' = 'already_active';

  -- QA-31C: Abort halfway through chunked promotion clears partial projections cleanly (ZERO half-promoted rows!)
  declare
    r2 uuid := 'c2000000-0000-4000-8000-000000000002';
    ep2 uuid := 'c2000000-0000-4000-8000-000000000012';
    mig2 uuid := 'c2000000-0000-4000-8000-000000000022';
    tok2 text := repeat('6', 64);
  begin
    insert into nohut_private.restaurants(restaurant_id) values (r2);
    insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r2, ep2);
    insert into nohut_private.windows_agents(agent_id, restaurant_id, authority_epoch, windows_device_id, token_sha256, expires_at)
    values (gen_random_uuid(), r2, ep2, gen_random_uuid(), sha256(convert_to(tok2, 'UTF8')), clock_timestamp() + interval '1 day');

    res := public.nohut_agent_begin_initial_sync(tok2, mig2, 10, 10, manifest, true);
    assert res->>'status' = 'accepted';
    res := public.nohut_agent_upload_snapshot_batch(tok2, mig2, b1, 'employees', 1, h1, ev1);
    assert res->>'status' = 'accepted';
    res := public.nohut_agent_upload_snapshot_batch(tok2, mig2, b2, 'qrMenuState', 1, h2, ev2);
    assert res->>'status' = 'accepted';

    -- Promote only chunk 1 (employees lands in live table while status is still 'verifying')
    res := public.nohut_agent_promote_initial_sync_chunk(tok2, mig2, 2, manifest, 1);
    assert res->>'status' = 'in_progress';
    assert (select count(*) from nohut_private.employees where restaurant_id = r2) = 1;

    -- Abort mid-promotion -> MUST clear partial projections and purge staged batches
    res := public.nohut_agent_abort_initial_sync(tok2, mig2, 'aborted_mid_promotion_test');
    assert res->>'status' = 'safely_aborted';
    assert (res->>'cleared_partial_projections')::boolean = true;
    assert (select count(*) from nohut_private.employees where restaurant_id = r2) = 0, 'partial promoted employees must be cleared on abort';
    assert (select count(*) from nohut_private.migration_staged_batches where restaurant_id = r2) = 0, 'staged batches must be purged on abort';
  end;
end $$;

rollback;
