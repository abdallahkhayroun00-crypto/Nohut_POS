-- Synthetic: the team's week. Colleagues see plan and hours, never pay or notes.
begin;
do $$
declare
  r1 uuid := 'f9000000-0000-4000-8000-000000000001';
  ep1 uuid := 'f9000000-0000-4000-8000-000000000011';
  boss uuid := 'f9000000-0000-4000-8000-000000000101';
  ayse uuid := 'f9000000-0000-4000-8000-000000000102';
  can uuid := 'f9000000-0000-4000-8000-000000000103';
  d1 uuid := 'f9000000-0000-4000-8000-000000000201'; d2 uuid := 'f9000000-0000-4000-8000-000000000202';
  s1 uuid := 'f9000000-0000-4000-8000-000000000301'; s2 uuid := 'f9000000-0000-4000-8000-000000000302';
  e1 uuid := 'f9000000-0000-4000-8000-000000000401'; e2 uuid := 'f9000000-0000-4000-8000-000000000402';
  e3 uuid := 'f9000000-0000-4000-8000-000000000403'; e4 uuid := 'f9000000-0000-4000-8000-000000000404';
  today date := (now() at time zone 'Europe/Istanbul')::date;
  ws date := nohut_private.monday_of((now() at time zone 'Europe/Istanbul')::date);
  res jsonb; p jsonb; refused boolean := false;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.sync_migrations(restaurant_id, migration_id, authority_epoch, snapshot_revision, snapshot_seq, schema_version, manifest_sha256, status)
    values (r1, gen_random_uuid(), ep1, 1, 1, 1, repeat('a', 64), 'active');
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner) values
    (boss, r1, 'syn_tw_boss', 1, 'Yönetici', true), (ayse, r1, 'syn_tw_ayse', 2, 'Personel', false), (can, r1, 'syn_tw_can', 3, 'Personel', false);
  perform nohut_private.enroll_device(boss, d1, s1, 'yonetici', 'Phone');
  perform nohut_private.enroll_device(ayse, d2, s2, 'personel', 'Phone');
  insert into nohut_private.user_grants(user_id, operation_id, granted_by) values (ayse, 'shifts.self', boss);
  insert into nohut_private.employees(restaurant_id, employee_id, display_name, active, entity_version, source_revision, updated_at, pay_type, pay_rate_kurus) values
    (r1, e1, 'Syn Patron', true, 1, 1, now(), null, null), (r1, e2, 'Syn Ayşe', true, 1, 1, now(), 'Saatlik', 10000),
    (r1, e3, 'Syn Can', true, 1, 1, now(), 'Saatlik', 98765), (r1, e4, 'Syn Eski', false, 1, 1, now(), 'Saatlik', 10000);
  insert into nohut_private.employee_source_ids(restaurant_id, local_id, employee_id) values (r1, 1, e1), (r1, 2, e2), (r1, 3, e3), (r1, 4, e4);
  insert into nohut_private.staff_profiles(user_id, restaurant_id, phone, photo_url) values (can, r1, '5550000000', 'https://example.invalid/c.jpg');
  insert into nohut_private.shift_plans(restaurant_id, plan_id, employee_id, employee_label, planned_day, start_minute, end_minute, ends_next_day,
      day_off, break_minutes, note, cancelled, created_at, created_by_label, local_updated_at, updated_by_label, source_revision) values
    (r1, 'p1', e3, 'Syn Can', ws, 600, 1080, false, false, 0, 'gizli not', false, now(), 'x', now(), 'x', 1),
    (r1, 'p2', e3, 'Syn Can', ws + 1, 0, 0, false, true, 0, '', false, now(), 'x', now(), 'x', 1),
    (r1, 'p3', e3, 'Syn Can', ws + 2, 600, 660, false, false, 0, '', true, now(), 'x', now(), 'x', 1),
    (r1, 'p4', e3, 'Syn Can', ws + 7, 600, 660, false, false, 0, '', false, now(), 'x', now(), 'x', 1);
  insert into nohut_private.shifts(restaurant_id, shift_id, employee_id, employee_label, started_at, source, source_revision, break_minutes, note, created_at, local_updated_at, voided)
    values (r1, 'mw_1', e3, 'Syn Can', now() - interval '30 minutes', 'manual', 1, 0, 'gizli not', now(), now(), false);
  -- Can's plan for next week, while the POS is off.
  insert into nohut_private.commands(restaurant_id, request_id, authority_epoch, envelope, issued_at, expires_at, state)
    values (r1, 'f9000000-0000-4000-8000-000000000701', ep1, jsonb_build_object('request_id', 'f9000000-0000-4000-8000-000000000701', 'restaurant_id', r1,
      'authority_epoch', ep1, 'issued_at', now(), 'expires_at', now() + interval '6 days', 'actor', '{}'::jsonb, 'payload_sha256', repeat('0', 64),
      'actor_user_id', can, 'action_type', 'plan_save', 'payload', jsonb_build_object('action', 'plan_save', 'date', ws + 8, 'start', '11:00', 'end', '19:00', 'dayOff', false, 'note', 'gizli not')),
      now(), now() + interval '6 days', 'pending');

  -- Personel: everybody's plan and hours; no pay, note, phone; no owner without a plan; nobody who left.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', ayse, 'session_id', s2, 'aal', 'aal1')::text, true);
  set local role authenticated;
  res := public.nohut_team_week_view(d2, 'personel', (select 1::bigint));
  reset role;
  assert res->>'today' = today::text and res->>'weekStart' = ws::text, 'dates';
  assert (select string_agg(x->>'name', ',' order by x->>'name') from jsonb_array_elements(res->'people') x) = 'Syn Ayşe,Syn Can', res::text;
  assert (select (x->>'me')::boolean from jsonb_array_elements(res->'people') x where x->>'name' = 'Syn Ayşe'), 'me';
  assert res::text !~ 'gizli|rateCents|payType|98765|5550000000', res::text;
  select x into p from jsonb_array_elements(res->'people') x where x->>'name' = 'Syn Can';
  assert jsonb_array_length(p->'plans') = 2 and p->'plans'->0->>'start' = '10:00' and (p->'plans'->1->>'dayOff')::boolean, p::text;
  assert jsonb_array_length(p->'work') = 1 and p->'work'->0->'end' = 'null'::jsonb and p->>'photoUrl' like '%c.jpg', p::text;
  -- Next week: the plan that waits comes along; today's open Mesai does not.
  set local role authenticated;
  res := public.nohut_team_week_view(d2, 'personel', 1, ws + 9);
  reset role;
  select x into p from jsonb_array_elements(res->'people') x where x->>'name' = 'Syn Can';
  assert res->>'weekStart' = (ws + 7)::text and jsonb_array_length(p->'plans') = 1 and p->'work' = '[]'::jsonb
    and p->'writes'->0->'payload'->>'start' = '11:00', p::text;

  -- Yönetici: with the rate.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'session_id', s1, 'aal', 'aal1')::text, true);
  set local role authenticated;
  res := public.nohut_team_week_view(d1, 'yonetici', 1);
  reset role;
  assert (select (x->>'rateCents')::int from jsonb_array_elements(res->'people') x where x->>'name' = 'Syn Can') = 98765, res::text;

  -- Yönetici plans Can's Vardiya (owner 2026-12-24): seen by both, waits 7 days.
  assert nohut_private.enqueue_command(boss, s1, d1, 'yonetici', 1, 'f9000000-0000-4000-8000-000000000702', 'staff_plan_save',
    jsonb_build_object('action', 'plan_save', 'employeeId', 3, 'date', ws + 9, 'start', '10:30', 'end', '21:30', 'dayOff', false, 'repeatWeeks', 4)::text) = 'accepted';
  assert (select envelope->>'operation' = 'shifts.self' and expires_at - issued_at = interval '7 days' and envelope->>'actor_user_id' = boss::text
    from nohut_private.commands where request_id = 'f9000000-0000-4000-8000-000000000702'), 'staff plan';
  set local role authenticated;
  res := public.nohut_team_week_view(d1, 'yonetici', 1, ws + 7);
  reset role;
  select x into p from jsonb_array_elements(res->'people') x where x->>'name' = 'Syn Can';
  assert jsonb_array_length(p->'writes') = 2 and p->'writes'->1->'payload'->>'start' = '10:30', p::text;
  assert (select coalesce(sum(jsonb_array_length(x->'writes')), 0) from jsonb_array_elements(res->'people') x where x->>'name' <> 'Syn Can') = 0, res::text;
  perform nohut_private.validate_command_payload('staff_plan_save', jsonb_build_object('action', 'plan_save', 'employeeId', 3, 'date', ws + 9,
    'start', '10:30', 'end', '21:30', 'dayOff', false, 'repeatWeeks', 4, 'confirmOverlap', true));
  perform nohut_private.validate_command_payload('staff_plan_save', jsonb_build_object('action', 'plan_save', 'employeeId', 3, 'date', ws + 9,
    'start', '', 'end', '', 'dayOff', true, 'repeatWeeks', 0));
  perform nohut_private.validate_command_payload('staff_plan_cancel', jsonb_build_object('action', 'plan_cancel', 'employeeId', 3, 'id', 'p1', 'expectedUpdatedAt', 'x'));
  -- Ayşe's own, written by the Yönetici, is in her own week too.
  assert nohut_private.enqueue_command(boss, s1, d1, 'yonetici', 1, 'f9000000-0000-4000-8000-000000000703', 'staff_plan_save',
    jsonb_build_object('action', 'plan_save', 'employeeId', 2, 'date', ws + 9, 'start', '', 'end', '', 'dayOff', true)::text) = 'accepted';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', ayse, 'session_id', s2, 'aal', 'aal1')::text, true);
  set local role authenticated;
  res := public.nohut_work_writes(d2, 'personel', 1);
  reset role;
  assert jsonb_array_length(res->'items') = 1 and (res->'items'->0->'payload'->>'dayOff')::boolean, res::text;
  -- An employee plans for a colleague too; without the right nobody does.
  assert nohut_private.enqueue_command(ayse, s2, d2, 'personel', 1, 'f9000000-0000-4000-8000-000000000704', 'staff_plan_save',
    jsonb_build_object('action', 'plan_save', 'employeeId', 3, 'date', ws + 9, 'start', '10:30', 'end', '21:30')::text) = 'accepted';
  refused := false;
  begin
    perform nohut_private.validate_command_payload('staff_plan_cancel', jsonb_build_object('action', 'plan_cancel', 'id', 'p1', 'expectedUpdatedAt', 'x'));
  exception when sqlstate '22023' then refused := true;
  end;
  assert refused, 'employee';

  refused := false;
  -- No permission, no answer; nothing for the public.
  delete from nohut_private.user_grants where user_id = ayse;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', ayse, 'session_id', s2, 'aal', 'aal1')::text, true);
  begin
    set local role authenticated;
    perform public.nohut_team_week_view(d2, 'personel', (select permission_version from (values (1::bigint)) v(permission_version)));
  exception when insufficient_privilege then refused := true;
  end;
  reset role;
  assert refused, 'permission';
  refused := false;
  begin
    perform nohut_private.enqueue_command(ayse, s2, d2, 'personel', (select permission_version from nohut_private.app_users where user_id = ayse), gen_random_uuid(), 'staff_plan_save',
      jsonb_build_object('action', 'plan_save', 'employeeId', 3, 'date', ws + 9, 'start', '10:30', 'end', '21:30')::text);
  exception when insufficient_privilege then refused := true;
  end;
  assert refused, 'staff plan without the right';
  assert not has_function_privilege('anon', 'public.nohut_team_week_view(uuid,text,bigint,date)', 'execute'), 'anon';
end $$;
rollback;
