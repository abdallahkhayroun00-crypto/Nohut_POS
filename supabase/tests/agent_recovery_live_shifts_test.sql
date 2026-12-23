-- Synthetic tests: what the cloud holds beyond a POS that lost its last
-- seconds, purchases for the slip, and hours that count before the POS sends them.
begin;
do $$
declare
  r1 uuid := 'f8000000-0000-4000-8000-000000000001';
  ep1 uuid := 'f8000000-0000-4000-8000-000000000011';
  staff uuid := 'f8000000-0000-4000-8000-000000000102';
  d2 uuid := 'f8000000-0000-4000-8000-000000000202';
  s2 uuid := 'f8000000-0000-4000-8000-000000000302';
  e2 uuid := 'f8000000-0000-4000-8000-000000000402';
  tok constant text := repeat('f8', 32);
  today date := (now() at time zone 'Europe/Istanbul')::date;
  day date := (now() at time zone 'Europe/Istanbul')::date - 1;
  res jsonb;
  caught boolean := false;
  -- One phone command; the POS answered with p_rev (null = still waiting).
  put constant text := $q$insert into nohut_private.commands(restaurant_id, request_id, authority_epoch, envelope, issued_at, expires_at, state, result)
    values ($1, $2, $3, jsonb_build_object('request_id', $2, 'restaurant_id', $1, 'authority_epoch', $3, 'issued_at', $7, 'expires_at', $7 + interval '6 days',
        'actor', '{}'::jsonb, 'payload_sha256', repeat('0', 64), 'actor_user_id', $4, 'action_type', $5, 'payload', $6), $7, $7 + interval '6 days',
      case when $8 is null then 'pending' else 'confirmed' end, case when $8 is not null then jsonb_build_object('ok', true, 'state', 'confirmed', 'revision', $8) end)$q$;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.sync_migrations(restaurant_id, migration_id, authority_epoch, snapshot_revision, snapshot_seq, schema_version, manifest_sha256, status)
    values (r1, gen_random_uuid(), ep1, 1, 1, 1, repeat('a', 64), 'active');
  insert into nohut_private.sync_checkpoints(restaurant_id, authority_epoch, last_acked_seq, last_acked_revision) values (r1, ep1, 7, 50);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner)
    values (staff, r1, 'syn_rstaff', 2, 'Personel', false);
  perform nohut_private.enroll_device(staff, d2, s2, 'personel', 'Phone');
  insert into nohut_private.user_grants(user_id, operation_id, granted_by)
    select staff, op, staff from unnest(array['shifts.self', 'payroll.self.view']) op;
  insert into nohut_private.employees(restaurant_id, employee_id, display_name, active, entity_version, source_revision, updated_at)
    values (r1, e2, 'Syn Personel', true, 1, 1, now());
  insert into nohut_private.employee_source_ids(restaurant_id, local_id, employee_id) values (r1, 2, e2);
  insert into nohut_private.shifts(restaurant_id, shift_id, employee_id, employee_label, started_at, source, source_revision, break_minutes, note, created_at, local_updated_at, voided)
    values (r1, 'mw_open', e2, 'Syn Personel', (day + time '11:00') at time zone 'Europe/Istanbul', 'manual', 40, 0, '', now() - interval '1 day', now() - interval '1 day', false);

  -- 1. Çıkış written while the POS is off counts at once, for the person and
  --    for Yönetici; a later correction of the same record wins.
  execute put using r1, 'f8000000-0000-4000-8000-000000000701', ep1, staff, 'work_save',
    jsonb_build_object('action', 'work_save', 'id', 'mw_open', 'date', day, 'start', '11:00', 'end', '22:00'), now() - interval '3 hours', null::int;
  execute put using r1, 'f8000000-0000-4000-8000-000000000702', ep1, staff, 'work_save',
    jsonb_build_object('action', 'work_save', 'id', 'mw_open', 'date', day, 'start', '11:00', 'end', '22:30'), now() - interval '2 hours', 60;
  assert (select count(*) = 1 and bool_and(extract(epoch from ended_at - started_at) = 11.5 * 3600) from nohut_private.live_shifts(r1)), 'Çıkış';
  assert (nohut_private.owner_team_week(r1, day)->'worked'->0->>'minutes')::int = 690
    and nohut_private.owner_team_week(r1, day)->'worked'->0->>'open' = 'false', 'team view';
  -- 2. A new Mesai past midnight, and one that is thrown away again.
  execute put using r1, 'f8000000-0000-4000-8000-000000000703', ep1, staff, 'work_save',
    jsonb_build_object('action', 'work_save', 'date', day - 1, 'start', '20:00', 'end', '01:00'), now() - interval '2 hours', null::int;
  assert (select count(*) = 1 from nohut_private.live_shifts(r1) where ended_at - started_at = interval '5 hours'), 'midnight';
  execute put using r1, 'f8000000-0000-4000-8000-000000000704', ep1, staff, 'work_void',
    jsonb_build_object('action', 'work_void', 'id', 'mw_f8000000-0000-4000-8000-000000000703'), now() - interval '1 hour', null::int;
  assert (select count(*) = 1 from nohut_private.live_shifts(r1)), 'void';
  -- 3. The person's phone: confirmed two hours ago, not uploaded, still there.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
  set local role authenticated;
  res := public.nohut_work_writes(d2, 'personel', 1);
  reset role;
  assert exists (select 1 from jsonb_array_elements(res->'items') x where x->>'requestId' like '%702' and x->>'state' = 'confirmed'), res::text;
  -- Uploaded: the copy of the POS is the truth again.
  update nohut_private.sync_checkpoints set last_acked_revision = 60 where restaurant_id = r1;
  update nohut_private.shifts set ended_at = (day + time '22:30') at time zone 'Europe/Istanbul', local_updated_at = now() - interval '2 hours' where restaurant_id = r1;
  assert (select count(*) = 1 from nohut_private.live_shifts(r1)), 'uploaded';
  set local role authenticated;
  res := public.nohut_work_writes(d2, 'personel', 1);
  reset role;
  assert not exists (select 1 from jsonb_array_elements(res->'items') x where x->>'requestId' like '%702'), 'uploaded write is over';

  -- 4. The recovery read, for a live agent only, changes nothing.
  insert into nohut_private.windows_agents(agent_id, restaurant_id, authority_epoch, windows_device_id, token_sha256, expires_at)
    values (gen_random_uuid(), r1, ep1, d2, sha256(convert_to(tok, 'UTF8')), now() + interval '1 day');
  insert into nohut_private.sync_transactions(restaurant_id, authority_epoch, tx_id, source_revision, first_seq, last_seq, event_count, schema_version, body_sha256)
    values (r1, ep1, gen_random_uuid(), 50, 6, 7, 2, 1, repeat('a', 64)), (r1, ep1, gen_random_uuid(), 60, 8, 8, 1, 1, repeat('b', 64));
  update nohut_private.sync_checkpoints set last_acked_seq = 8 where restaurant_id = r1;
  insert into nohut_private.staff_claims(claim_id, restaurant_id, user_id, employee_local_id, employee_name, kind, spent_on, amount_kurus, what, place)
    values (gen_random_uuid(), r1, staff, 2, 'Syn Personel', 'masraf', today, 53419, 'Malzeme', 'Şakarlar'),
           (gen_random_uuid(), r1, staff, 2, 'Syn Personel', 'avans', today, 100, 'Avans', null);
  set local role anon;
  res := public.nohut_agent_recovery(tok, 7, 50);
  assert res->>'status' = 'ok' and res->>'last_acked_seq' = '8' and res->'transactions' = '[{"revision": 60, "first_seq": 8, "last_seq": 8}]'::jsonb
    and jsonb_array_length(res->'commands') = 1 and res->'commands'->0->>'revision' = '60', res::text;
  assert public.nohut_agent_recovery(tok, 7, 49)->>'status' = 'unknown_position', 'a position that never was';
  res := public.nohut_agent_staff_claims(tok);
  assert jsonb_array_length(res->'claims') = 1 and res->'claims'->0->>'place' = 'Şakarlar', res::text;
  begin
    perform public.nohut_agent_recovery(repeat('0', 64), 7, 50);
  exception when others then caught := true;
  end;
  reset role;
  assert caught, 'a wrong token was accepted';
end $$;
rollback;
