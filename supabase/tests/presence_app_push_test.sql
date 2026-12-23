-- Synthetic tests for Varım + app push (owner 2026-12-21): two Personel with
-- Varım on and every Yönetici get a table order; the one at home gets nothing.
begin;
do $$
declare
  r1 uuid := 'f3000000-0000-4000-8000-000000000001';
  ep1 uuid := 'f3000000-0000-4000-8000-000000000011';
  u uuid[] := array['f3000000-0000-4000-8000-000000000101', 'f3000000-0000-4000-8000-000000000102',
                    'f3000000-0000-4000-8000-000000000103', 'f3000000-0000-4000-8000-000000000104']::uuid[];
  d uuid[] := array['f3000000-0000-4000-8000-000000000201', 'f3000000-0000-4000-8000-000000000202',
                    'f3000000-0000-4000-8000-000000000203', 'f3000000-0000-4000-8000-000000000204']::uuid[];
  s uuid[] := array['f3000000-0000-4000-8000-000000000301', 'f3000000-0000-4000-8000-000000000302',
                    'f3000000-0000-4000-8000-000000000303', 'f3000000-0000-4000-8000-000000000304']::uuid[];
  token text := repeat('9', 64);
  cl text;
  res jsonb;
  got text;
  caught boolean;
  item jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner) values
    (u[1], r1, 'syn_boss', 1, 'Yönetici', true), (u[2], r1, 'syn_a', 2, 'Personel', false),
    (u[3], r1, 'syn_b', 3, 'Personel', false), (u[4], r1, 'syn_home', 4, 'Personel', false);
  for i in 1..4 loop
    cl := case when i = 1 then 'yonetici' else 'personel' end;
    perform nohut_private.enroll_device(u[i], d[i], s[i], cl, 'Phone');
    if i > 1 then
      insert into nohut_private.user_grants(user_id, operation_id, granted_by)
      select u[i], op, u[1] from unnest(array['menu.view', 'tables.view', 'online.view', 'shifts.self']) op;
    end if;
  end loop;
  insert into nohut_private.windows_agents(restaurant_id, authority_epoch, windows_device_id, token_sha256, expires_at)
    values (r1, ep1, 'f3000000-0000-4000-8000-000000000401', sha256(convert_to(token, 'UTF8')), now() + interval '1 day');

  for i in 1..4 loop
    cl := case when i = 1 then 'yonetici' else 'personel' end;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u[i], 'session_id', s[i], 'aal', 'aal1')::text, true);
    set local role authenticated;
    res := public.nohut_staff_presence(d[i], cl, 1);
    if (res->>'on')::boolean is distinct from (i = 1) or (res->>'always')::boolean is distinct from (i = 1) then
      raise exception 'default presence wrong for %: %', i, res;
    end if;
    perform public.nohut_app_push_subscribe(d[i], cl, 1, 'https://web.push.apple.com/syn-' || i, 'key', 'auth');
    if i in (2, 3) then
      res := public.nohut_staff_presence(d[i], cl, 1, true);
      if (res->>'on')::boolean is not true then raise exception 'Varım did not turn on'; end if;
    end if;
    reset role;
  end loop;

  -- Only real browser push services are accepted.
  set local role authenticated;
  caught := false;
  begin
    perform public.nohut_app_push_subscribe(d[4], 'personel', 1, 'https://web.push.apple.com.evil.test/x', 'k', 'a');
  exception when invalid_parameter_value then caught := true; end;
  if not caught then raise exception 'foreign push endpoint must be refused'; end if;
  reset role;

  item := jsonb_build_object('id', 'staff:1', 'category', 'order.table', 'severity', 'warning',
    'requiredPermission', 'tables.view', 'clients', jsonb_build_array('windows', 'personel', 'yonetici'),
    'title', 'Yeni sipariş · Masa 4', 'body', 'A', 'createdAt', now());
  set local role anon;
  res := public.nohut_agent_report_notifications(token, jsonb_build_object('sourceRevision', 5, 'items', jsonb_build_array(
    item, item || jsonb_build_object('id', 'old:1', 'createdAt', now() - interval '3 hours'))));
  if (res->>'queued')::int <> 1 then raise exception 'only the new recent one is queued: %', res; end if;
  res := public.nohut_agent_report_notifications(token, jsonb_build_object('sourceRevision', 6, 'items', jsonb_build_array(item)));
  if (res->>'queued')::int <> 0 then raise exception 'a repeat must not alert again'; end if;
  reset role;

  set local role service_role;
  select string_agg(right(m->>'endpoint', 1), ',' order by m->>'endpoint') into got
    from jsonb_array_elements(public.nohut_agent_app_push_claim(token)->'messages') m;
  if got is distinct from '1,2,3' then raise exception 'table order reached %, expected boss + two Varım', got; end if;
  if jsonb_array_length(public.nohut_agent_app_push_claim(token)->'messages') <> 0 then raise exception 'claimed twice'; end if;
  reset role;

  -- Nobody is alerted about the order they wrote; the others are.
  select username into got from nohut_private.app_users where user_id = u[2];
  set local role anon;
  perform public.nohut_agent_report_notifications(token, jsonb_build_object('sourceRevision', 7, 'items', jsonb_build_array(
    item || jsonb_build_object('id', 'staff:own', 'body', E'2x Falafel\nToplam 300,00 ₺ · ' || got))));
  reset role;
  set local role service_role;
  select string_agg(right(m->>'endpoint', 1), ',' order by m->>'endpoint') into got
    from jsonb_array_elements(public.nohut_agent_app_push_claim(token)->'messages') m;
  if got is distinct from '1,3' then raise exception 'own order reached %, expected 1,3', got; end if;
  reset role;
  if nohut_private.alert_is_own('review', (select username from nohut_private.app_users where user_id = u[2]), u[2])
    or nohut_private.alert_is_own('order.table', '', u[2]) or nohut_private.alert_is_own('order.table', null, null) then
    raise exception 'only the own table or Gel-Al order is held back'; end if;

  -- A review reaches management only; Varım off and a revoked session stop alerts.
  update nohut_private.staff_presence set on_duty = false where user_id = u[2];
  update nohut_private.sessions set revoked_at = now() where session_id = s[3];
  set local role anon;
  perform public.nohut_agent_report_notifications(token, jsonb_build_object('sourceRevision', 8, 'items', jsonb_build_array(
    item || jsonb_build_object('id', 'staff:2'),
    item || jsonb_build_object('id', 'review:1', 'category', 'review', 'requiredPermission', 'reviews.reply',
      'clients', jsonb_build_array('windows', 'yonetici')))));
  reset role;
  set local role service_role;
  select string_agg((m->>'id') || '>' || right(m->>'endpoint', 1), ',' order by m->>'id') into got
    from jsonb_array_elements(public.nohut_agent_app_push_claim(token)->'messages') m;
  if got is distinct from 'review:1>1,staff:2>1' then raise exception 'unexpected recipients %', got; end if;
  reset role;

  -- A Varım forgotten for a night ends by itself.
  update nohut_private.staff_presence set on_duty = true, changed_at = now() - interval '17 hours' where user_id = u[2];
  if nohut_private.wants_alerts(u[2]) then raise exception 'old Varım must expire'; end if;

  -- Mesai waits for a closed POS (up to 7 days), also after signing out; it is
  -- visible to its writer. Another command keeps 15 minutes.
  insert into nohut_private.sync_migrations(restaurant_id, migration_id, authority_epoch, snapshot_revision, snapshot_seq,
      schema_version, manifest_sha256, status)
    values (r1, gen_random_uuid(), ep1, 0, 0, 1, repeat('a', 64), 'active');
  perform nohut_private.enqueue_command(u[4], s[4], d[4], 'personel', 1, 'f3000000-0000-4000-8000-000000000501', 'work_save',
    '{"action":"work_save","date":"2026-12-21","start":"11:32","end":"22:35"}');
  if (select expires_at - issued_at from nohut_private.commands where request_id = 'f3000000-0000-4000-8000-000000000501')
      <> interval '7 days' then raise exception 'work_save must wait 7 days'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u[4], 'session_id', s[4], 'aal', 'aal1')::text, true);
  set local role authenticated;
  res := public.nohut_work_writes(d[4], 'personel', 1)->'items';
  if jsonb_array_length(res) <> 1 or res->0->>'state' <> 'pending' or res->0->'payload'->>'end' <> '22:35' then
    raise exception 'waiting Mesai not shown: %', res; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u[2], 'session_id', s[2], 'aal', 'aal1')::text, true);
  if public.nohut_work_writes(d[2], 'personel', 1)->'items' <> '[]'::jsonb then raise exception 'saw a colleague''s Mesai'; end if;
  reset role;
  -- Refused stays visible until the same day is written again.
  update nohut_private.commands set state = 'rejected', result = '{"state":"rejected","message":"Çakışma"}'
   where request_id = 'f3000000-0000-4000-8000-000000000501';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u[4], 'session_id', s[4], 'aal', 'aal1')::text, true);
  set local role authenticated;
  if public.nohut_work_writes(d[4], 'personel', 1)->'items'->0->>'message' <> 'Çakışma' then raise exception 'refusal hidden'; end if;
  reset role;
  perform nohut_private.enqueue_command(u[4], s[4], d[4], 'personel', 1, 'f3000000-0000-4000-8000-000000000502', 'work_save',
    '{"action":"work_save","date":"2026-12-21","start":"11:32","end":"22:30"}');
  set local role authenticated;
  res := public.nohut_work_writes(d[4], 'personel', 1)->'items';
  if jsonb_array_length(res) <> 1 or res->0->>'state' <> 'pending' then raise exception 'old refusal still shown: %', res; end if;
  reset role;
  update nohut_private.sessions set revoked_at = now() where session_id = s[4];
  if (select nohut_private.command_still_authorized(r1, envelope) from nohut_private.commands
       where request_id = 'f3000000-0000-4000-8000-000000000501') is not true then
    raise exception 'signing out cancelled the waiting Mesai'; end if;
  if (select nohut_private.command_still_authorized(r1, envelope || '{"action_type":"clock_in_out"}') from nohut_private.commands
       where request_id = 'f3000000-0000-4000-8000-000000000501') is not false then
    raise exception 'only Mesai/Vardiya outlive the session'; end if;
  delete from nohut_private.user_grants where user_id = u[4] and operation_id = 'shifts.self';
  if (select nohut_private.command_still_authorized(r1, envelope) from nohut_private.commands
       where request_id = 'f3000000-0000-4000-8000-000000000501') is not false then
    raise exception 'a removed grant must stop it'; end if;
  insert into nohut_private.user_grants(user_id, operation_id, granted_by) values (u[4], 'shifts.self', u[1]);
  update nohut_private.devices set revoked_at = now() where device_id = d[4];
  if (select nohut_private.command_still_authorized(r1, envelope) from nohut_private.commands
       where request_id = 'f3000000-0000-4000-8000-000000000501') is not false then
    raise exception 'a blocked phone must stop it'; end if;
end $$;
rollback;
