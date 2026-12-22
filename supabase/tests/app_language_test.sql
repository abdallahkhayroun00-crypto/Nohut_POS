-- Synthetic tests for the language per person (owner 2026-12-22).
begin;
do $$
declare
  r1 uuid := 'f4000000-0000-4000-8000-000000000001';
  ep1 uuid := 'f4000000-0000-4000-8000-000000000011';
  u uuid[] := array['f4000000-0000-4000-8000-000000000101', 'f4000000-0000-4000-8000-000000000102']::uuid[];
  d uuid[] := array['f4000000-0000-4000-8000-000000000201', 'f4000000-0000-4000-8000-000000000202']::uuid[];
  s uuid[] := array['f4000000-0000-4000-8000-000000000301', 'f4000000-0000-4000-8000-000000000302']::uuid[];
  token text := repeat('8', 64);
  res jsonb;
  caught boolean;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner) values
    (u[1], r1, 'syn_lang_a', 1, 'Yönetici', true), (u[2], r1, 'syn_lang_b', 2, 'Yönetici', false);
  insert into nohut_private.user_grants(user_id, operation_id, granted_by)
    select u[2], op, u[1] from unnest(array['menu.view', 'tables.view']) op;
  insert into nohut_private.windows_agents(restaurant_id, authority_epoch, windows_device_id, token_sha256, expires_at)
    values (r1, ep1, 'f4000000-0000-4000-8000-000000000401', sha256(convert_to(token, 'UTF8')), now() + interval '1 day');
  for i in 1..2 loop
    perform nohut_private.enroll_device(u[i], d[i], s[i], 'yonetici', 'Phone');
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u[i], 'session_id', s[i], 'aal', 'aal1')::text, true);
    set local role authenticated;
    res := public.nohut_app_language(d[i], 'yonetici', 1);
    if res is distinct from '{"status": "ok", "lang": null}' then raise exception 'nothing chosen yet: %', res; end if;
    perform public.nohut_app_push_subscribe(d[i], 'yonetici', 1, 'https://web.push.apple.com/lang-' || i, 'key', 'auth');
    reset role;
  end loop;

  -- The second person chooses Arabic; the first keeps Turkish.
  set local role authenticated;
  if public.nohut_app_language(d[2], 'yonetici', 1, 'ar')->>'lang' is distinct from 'ar'
    or public.nohut_app_language(d[2], 'yonetici', 1)->>'lang' is distinct from 'ar' then
    raise exception 'the choice was not kept';
  end if;
  caught := false;
  begin perform public.nohut_app_language(d[2], 'yonetici', 1, 'de');
  exception when invalid_parameter_value then caught := true; end;
  if not caught then raise exception 'an unknown language must be refused'; end if;
  caught := false;
  begin perform public.nohut_app_language(d[1], 'yonetici', 1, 'fr');  -- another person's phone
  exception when insufficient_privilege then caught := true; end;
  if not caught then raise exception 'a foreign device must be refused'; end if;
  reset role;

  set local role anon;
  perform public.nohut_agent_report_notifications(token, jsonb_build_object('sourceRevision', 5, 'items', jsonb_build_array(
    jsonb_build_object('id', 'staff:lang', 'category', 'order.table', 'severity', 'warning', 'requiredPermission', 'tables.view',
      'clients', jsonb_build_array('windows', 'personel', 'yonetici'), 'title', 'Yeni sipariş · Masa 4', 'body', 'A', 'createdAt', now()))));
  reset role;
  res := public.nohut_agent_app_push_claim(token)->'messages';
  if (select jsonb_object_agg(m->>'endpoint', m->>'lang') from jsonb_array_elements(res) m) is distinct from
     '{"https://web.push.apple.com/lang-1": "tr", "https://web.push.apple.com/lang-2": "ar"}'::jsonb then
    raise exception 'each phone in its own language: %', res;
  end if;
end $$;
rollback;
