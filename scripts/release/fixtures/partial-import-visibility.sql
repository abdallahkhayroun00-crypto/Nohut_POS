-- RE-07 independent release regression. Intentionally fails on b6d641b/cb968db.
-- Run ONLY in a disposable DB named synthetic_release_visibility_* with all
-- canonical migrations and the CI auth stub installed. Never production.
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
  if current_database() not like 'synthetic_release_visibility_%' then
    raise exception 'Synthetic release visibility database required';
  end if;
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


  insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner,active,pos_employee_id,permission_version)
  values ('c1000000-0000-4000-8000-000000000041',r1,'synthetic_release_owner','Yönetici',true,true,1,1);
  perform nohut_private.enroll_device('c1000000-0000-4000-8000-000000000041','c1000000-0000-4000-8000-000000000042','c1000000-0000-4000-8000-000000000043','yonetici','Synthetic release phone');
  assert nohut_private.authorize('c1000000-0000-4000-8000-000000000041','c1000000-0000-4000-8000-000000000043','c1000000-0000-4000-8000-000000000042','yonetici','menu.view',1)='ok';
  assert (select status from nohut_private.sync_migrations where migration_id=mig1)='verifying';
  perform set_config('request.jwt.claims','{"sub":"c1000000-0000-4000-8000-000000000041","session_id":"c1000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
end $$;
set local role authenticated;
do $$ declare v jsonb; begin
  begin
    v:=public.nohut_qr_menu_view('c1000000-0000-4000-8000-000000000042','yonetici',1);
  exception when insufficient_privilege or object_not_in_prerequisite_state then
    raise notice 'PASS: unactivated projection read refused';
    return;
  end;
  raise notice 'BEFORE ACTIVATION available=%, stamp=%, syncMeta=%',v->>'available',v->>'stamp',v->'syncMeta';
  assert v->>'available' is distinct from 'true','RE-07: authenticated client can read an unactivated snapshot';
end $$;
rollback;
