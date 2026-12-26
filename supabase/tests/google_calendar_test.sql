-- Synthetic: Vardiya in Google Calendar. Each person sees and links only
-- themselves; a change from Google is their own checked command.
begin;
do $$
declare
  r1 uuid := 'fa000000-0000-4000-8000-000000000001'; ep1 uuid := 'fa000000-0000-4000-8000-000000000011';
  boss uuid := 'fa000000-0000-4000-8000-000000000101'; ayse uuid := 'fa000000-0000-4000-8000-000000000102'; tst uuid := 'fa000000-0000-4000-8000-000000000103';
  d1 uuid := 'fa000000-0000-4000-8000-000000000201'; d2 uuid := 'fa000000-0000-4000-8000-000000000202';
  s1 uuid := 'fa000000-0000-4000-8000-000000000301'; s2 uuid := 'fa000000-0000-4000-8000-000000000302';
  e1 uuid := 'fa000000-0000-4000-8000-000000000401'; e2 uuid := 'fa000000-0000-4000-8000-000000000402';
  q1 uuid := 'fa000000-0000-4000-8000-000000000701'; q2 uuid := 'fa000000-0000-4000-8000-000000000702';
  today date := (now() at time zone 'Europe/Istanbul')::date;
  k text; ticket text; res jsonb; l jsonb; refused boolean;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.sync_migrations(restaurant_id, migration_id, authority_epoch, snapshot_revision, snapshot_seq, schema_version, manifest_sha256, status)
    values (r1, gen_random_uuid(), ep1, 1, 1, 1, repeat('a', 64), 'active');
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner) values
    (boss, r1, 'syn_gc_boss', 1, 'Yönetici', true), (ayse, r1, 'syn_gc_ayse', 2, 'Personel', false), (tst, r1, 'syn_gc_test', null, 'Personel', false);
  perform nohut_private.enroll_device(boss, d1, s1, 'yonetici', 'Phone');
  perform nohut_private.enroll_device(ayse, d2, s2, 'personel', 'Phone');
  insert into nohut_private.user_grants(user_id, operation_id, granted_by) values (ayse, 'shifts.self', boss);
  insert into nohut_private.employees(restaurant_id, employee_id, display_name, active, entity_version, source_revision, updated_at) values
    (r1, e1, 'Syn Patron', true, 1, 1, now()), (r1, e2, 'Syn Ayşe', true, 1, 1, now());
  insert into nohut_private.employee_source_ids(restaurant_id, local_id, employee_id) values (r1, 1, e1), (r1, 2, e2);
  insert into nohut_private.shift_plans(restaurant_id, plan_id, employee_id, employee_label, planned_day, start_minute, end_minute, ends_next_day,
      day_off, break_minutes, note, cancelled, created_at, created_by_label, local_updated_at, updated_by_label, source_revision) values
    (r1, 'g1', e2, 'x', today + 1, 630, 990, false, false, 0, 'kasa', false, now(), 'x', '2026-12-24 10:00:00.123456+00', 'x', 1),
    (r1, 'g2', e2, 'x', today + 2, 600, 660, false, false, 0, '', true, now(), 'x', now(), 'x', 1),
    (r1, 'g3', e2, 'x', today - 1, 600, 660, false, false, 0, '', false, now(), 'x', now(), 'x', 1),
    (r1, 'g4', e1, 'x', today + 1, 600, 660, false, false, 0, '', false, now(), 'x', now(), 'x', 1);
  select key into k from nohut_private.gcal_key;

  -- The phone gets a ticket; it works once, and only for ten minutes.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', ayse, 'session_id', s2, 'aal', 'aal1')::text, true);
  set local role authenticated;
  assert public.nohut_gcal_view(d2, 'personel', 1)->>'state' = 'off', 'not linked';
  res := public.nohut_gcal_start(d2, 'personel', 1);
  refused := false;
  begin perform public.nohut_gcal_view(d1, 'yonetici', 1); exception when insufficient_privilege then refused := true; end;
  assert refused, 'device of somebody else';
  refused := false;
  begin perform public.nohut_gcal_begin(k); exception when insufficient_privilege then refused := true; end;
  assert refused, 'the phone never reaches tokens';
  reset role;
  ticket := split_part(res->>'url', '?s=', 2);
  assert ticket ~ '^[0-9a-f]{64}$' and not exists (select 1 from nohut_private.gcal_states where state_sha256 = ticket), 'only its hash is kept';
  set local role service_role;
  assert public.nohut_gcal_ticket(ticket, false)->>'user' = ayse::text and public.nohut_gcal_ticket('x', false)->>'status' = 'unknown', 'look';
  assert public.nohut_gcal_ticket(ticket, true)->>'status' = 'ok' and public.nohut_gcal_ticket(ticket, true)->>'status' = 'unknown', 'once';
  perform public.nohut_gcal_link(ayse, 'cal-1', 'refresh-1');
  refused := false;
  begin perform public.nohut_gcal_begin(repeat('0', 64)); exception when insufficient_privilege then refused := true; end;
  assert refused, 'key';

  -- One turn: her plans from today on, nobody else's; nobody takes the same turn.
  res := public.nohut_gcal_begin(k);
  l := res->'links'->0;
  assert jsonb_array_length(res->'links') = 1 and l->>'user' = ayse::text and l->>'refreshToken' = 'refresh-1' and l->>'today' = today::text, res::text;
  assert (select string_agg(x->>'id', ',' order by x->>'id') from jsonb_array_elements(l->'plans') x) = 'g1,g2', l::text;
  assert (select (x->>'start') || (x->>'end') || (x->>'note') || (x->>'updatedAt') from jsonb_array_elements(l->'plans') x where x->>'id' = 'g1')
    = '10:3016:30kasa2026-12-24T10:00:00.123456Z', l::text;
  assert public.nohut_gcal_begin(k)->'links' = '[]'::jsonb, 'busy';

  -- From Google: a new Vardiya and a change, as her own commands.
  assert public.nohut_gcal_take(ayse, 'ev-new', q1, jsonb_build_object('action', 'plan_save', 'date', (today + 3)::text, 'start', '18:00', 'end', '02:00',
    'dayOff', false, 'note', 'İş', 'repeatWeeks', 0, 'confirmOverlap', true), (today + 3)::text || '|18:00|02:00|0|İş')->>'status' = 'accepted', 'new';
  assert public.nohut_gcal_take(ayse, 'ev-1', q2, jsonb_build_object('action', 'plan_save', 'id', 'g1', 'expectedUpdatedAt', '2026-12-24T10:00:00.123456Z',
    'date', (today + 1)::text, 'start', '11:00', 'end', '12:00', 'dayOff', false, 'note', '', 'confirmOverlap', true), 'fp')->>'status' = 'accepted', 'edit';
  refused := false;
  begin perform public.nohut_gcal_take(ayse, 'x', gen_random_uuid(), '{"action":"work_save"}', null); exception when insufficient_privilege then refused := true; end;
  assert refused, 'planning only';
  assert public.nohut_gcal_store(ayse, now() - interval '1 day', '{}')->>'status' = 'late', 'lost turn';
  assert public.nohut_gcal_store(ayse, (l->>'busy')::timestamptz, jsonb_build_object('gone', '[]'::jsonb, 'problems', '[{"why":"days"}]'::jsonb,
    'map', jsonb_build_array(jsonb_build_object('plan', 'g1', 'event', 'ev-1', 'fp', (today + 1)::text || '|11:00|12:00|0|'))))->>'status' = 'ok', 'store';
  reset role;
  assert (select c.envelope->>'actor_user_id' = ayse::text and c.envelope->>'action_type' = 'plan_save' and c.expires_at > now() + interval '6 days'
    from nohut_private.commands c where c.request_id = q1::text), 'her command, waits for the POS';

  -- The next turn knows both, and what Nohut POS refused.
  update nohut_private.commands set state = 'rejected', result = '{"state":"rejected","message":"Olmaz"}' where request_id = q1::text;
  set local role service_role;
  l := public.nohut_gcal_begin(k)->'links'->0;
  assert jsonb_array_length(l->'map') = 2 and jsonb_array_length(l->'writes') = 1 and l->'writes'->0->>'requestId' = q2::text, l::text;
  assert l->'failed' = jsonb_build_array(jsonb_build_object('plan', 'vp_' || q1 || '_0', 'why', 'Olmaz')), l::text;
  perform public.nohut_gcal_store(ayse, (l->>'busy')::timestamptz, '{"error":"google_500"}');
  set local role authenticated;
  res := public.nohut_gcal_view(d2, 'personel', 1);
  assert res->>'state' = 'on' and (res->>'count')::int = 2 and res->'problems'->0->>'why' = 'days' and res->>'syncedAt' is not null
    and res->'next'->>0 = (today + 1)::text || '|11:00|12:00|0', res::text;
  assert res::text !~ 'refresh|cal-1', 'no token on the phone';
  assert public.nohut_gcal_now(d2, 'personel', 1)->>'status' = 'ok', 'now';
  reset role;

  -- Signed out on every phone: nothing is taken in her name.
  update nohut_private.sessions set revoked_at = now() where session_id = s2;
  assert public.nohut_gcal_take(ayse, 'ev-9', gen_random_uuid(), jsonb_build_object('action', 'plan_cancel', 'id', 'g1', 'expectedUpdatedAt', 'x'), null)->>'status' = 'signed_out', 'signed out';
  update nohut_private.sessions set revoked_at = null where session_id = s2;

  -- Linked again to the same calendar: compared anew. To another: from nothing.
  perform public.nohut_gcal_link(ayse, 'cal-1', 'refresh-2');
  assert (select count(*) = 2 and count(fp) = 0 from nohut_private.gcal_events where user_id = ayse), 'same calendar';
  perform public.nohut_gcal_link(ayse, 'cal-2', 'refresh-3');
  assert not exists (select 1 from nohut_private.gcal_events where user_id = ayse), 'other calendar';

  -- Leaving: gone for the phone at once, the token goes after Google knows.
  set local role authenticated;
  perform public.nohut_gcal_leave(d2, 'personel', 1);
  assert public.nohut_gcal_view(d2, 'personel', 1)->>'state' = 'off', 'left';
  reset role;
  l := public.nohut_gcal_begin(k)->'links'->0;
  assert l->>'state' = 'leaving' and l->>'refreshToken' = 'refresh-3' and not l ? 'plans', l::text;
  perform public.nohut_gcal_store(ayse, (l->>'busy')::timestamptz, '{"state":"off"}');
  assert (select state = 'off' and refresh_token is null from nohut_private.gcal_links where user_id = ayse), 'no token left';

  -- An inactive person is not read any more.
  perform public.nohut_gcal_link(ayse, 'cal-2', 'refresh-4');
  update nohut_private.app_users set active = false where user_id = ayse;
  assert public.nohut_gcal_begin(k)->'links' = '[]'::jsonb, 'inactive';
end $$;
rollback;
