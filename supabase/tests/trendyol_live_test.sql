-- Synthetic tests: Trendyol GO orders + reviews without the Windows POS.
begin;
do $$
declare
  r1 uuid := 'f4000000-0000-4000-8000-000000000001';
  ep1 uuid := 'f4000000-0000-4000-8000-000000000011';
  boss uuid := 'f4000000-0000-4000-8000-000000000101';
  staff uuid := 'f4000000-0000-4000-8000-000000000102';
  d1 uuid := 'f4000000-0000-4000-8000-000000000201';
  d2 uuid := 'f4000000-0000-4000-8000-000000000202';
  s1 uuid := 'f4000000-0000-4000-8000-000000000301';
  s2 uuid := 'f4000000-0000-4000-8000-000000000302';
  token text := repeat('8', 64);
  k text;
  res jsonb;
  ord jsonb;
  rev jsonb;
  caught boolean := false;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner) values
    (boss, r1, 'syn_tboss', 1, 'Yönetici', true), (staff, r1, 'syn_tstaff', 2, 'Personel', false);
  perform nohut_private.enroll_device(boss, d1, s1, 'yonetici', 'Phone');
  perform nohut_private.enroll_device(staff, d2, s2, 'personel', 'Phone');
  insert into nohut_private.user_grants(user_id, operation_id, granted_by)
    select staff, op, boss from unnest(array['menu.view', 'online.view']) op;
  insert into nohut_private.windows_agents(restaurant_id, authority_epoch, windows_device_id, token_sha256, expires_at)
    values (r1, ep1, 'f4000000-0000-4000-8000-000000000401', sha256(convert_to(token, 'UTF8')), now() + interval '1 day');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'session_id', s1, 'aal', 'aal1')::text, true);
  set local role authenticated;
  perform public.nohut_app_push_subscribe(d1, 'yonetici', 1, 'https://web.push.apple.com/syn-t', 'key', 'auth');
  res := public.nohut_trendyol_live_view(d1, 'yonetici', 1, 'orders');
  if res->>'status' <> 'empty' then raise exception 'nothing read yet: %', res; end if;
  reset role;
  select key into k from nohut_private.trendyol_live_key;

  ord := jsonb_build_array(
    jsonb_build_object('packageId', 'p1', 'orderNumber', '900', 'status', 'Created', 'createdAt', now(), 'totalCents', 100),
    jsonb_build_object('packageId', 'p2', 'orderNumber', '901', 'status', 'Created', 'createdAt', now() - interval '2 hours', 'totalCents', 100));
  rev := jsonb_build_array(jsonb_build_object('key', 'trendyol_go:1:2:a', 'reviewId', 'a', 'createdAt', now(), 'average', 45));
  set local role service_role;
  begin
    perform public.nohut_trendyol_live_begin('wrong', r1);
  exception when insufficient_privilege then caught := true; end;
  if not caught then raise exception 'a wrong key must be refused'; end if;
  res := public.nohut_trendyol_live_begin(k, r1);
  if (res->>'reviewsDue')::boolean is not true then raise exception 'first run reads reviews'; end if;
  res := public.nohut_trendyol_live_begin(k, r1);
  if (res->>'reviewsDue')::boolean then raise exception 'reviews only every 5 minutes'; end if;
  res := public.nohut_trendyol_live_store(r1, ord, rev, null);
  if (res->>'queued')::int <> 1 then raise exception 'one new order, no old order, no first-read reviews: %', res; end if;
  res := public.nohut_trendyol_live_store(r1, ord, null, 'reviews:http_401');
  if (res->>'queued')::int <> 1 then raise exception 'one message still waits, none added'; end if;
  res := public.nohut_trendyol_live_store(r1, null,
    rev || jsonb_build_array(jsonb_build_object('key', 'trendyol_go:1:2:b', 'reviewId', 'b', 'createdAt', now(), 'average', 20, 'comment', 'Soğuk')), null);
  if (res->>'queued')::int <> 2 then raise exception 'a new review alerts: %', res; end if;
  -- Accepted by itself before the first read: still a new order. Cancelled or
  -- finished ones are not.
  res := public.nohut_trendyol_live_store(r1, ord || jsonb_build_array(
    jsonb_build_object('packageId', 'p3', 'orderNumber', '902', 'status', 'Picking', 'createdAt', now(), 'totalCents', 100),
    jsonb_build_object('packageId', 'p4', 'orderNumber', '903', 'status', 'Cancelled', 'createdAt', now(), 'totalCents', 100)), null, null);
  if (res->>'queued')::int <> 3 then raise exception 'an order accepted at once must alert: %', res; end if;
  reset role;
  delete from nohut_private.app_push_outbox where notification_id = 'tgo:p3:new';
  set local role service_role;
  res := public.nohut_trendyol_push_claim(r1);
  if jsonb_array_length(res->'messages') <> 2 then raise exception 'yönetici gets both: %', res; end if;
  if not exists (select 1 from jsonb_array_elements(res->'messages') m where m->>'id' = 'tgo:p1:new' and m->>'body' like '%Toplam %₺ · %') then
    raise exception 'the alert must say what was ordered: %', res; end if;
  reset role;
  if nohut_private.order_alert_text('{"totalCents":125000,"pickup":true,"customerNote":" Acele\n lütfen ","lines":[
      {"name":"Falafel Dürüm","qty":2,"options":["Büyük"],"extras":["Humus"],"removed":["Soğan"]},{"name":"Ayran","qty":1,"options":[],"extras":[],"removed":[]}]}')
    <> E'2× Falafel Dürüm\n– Büyük\n– Ekstra: Humus\n– Çıkar: Soğan\n1× Ayran\nMüşteri notu: Acele lütfen\nToplam 1.250,00 ₺ · Gel-Al' then
    raise exception 'alert text layout'; end if;

  -- The POS sees the same order later: same id, no second alert.
  set local role anon;
  res := public.nohut_agent_report_notifications(token, jsonb_build_object('sourceRevision', 5, 'items', jsonb_build_array(
    jsonb_build_object('id', 'tgo:p1:new', 'category', 'order.platform', 'severity', 'urgent', 'requiredPermission', 'online.view',
      'clients', jsonb_build_array('windows', 'personel', 'yonetici'), 'title', 'T', 'body', '', 'createdAt', now()))));
  if (res->>'queued')::int <> 0 then raise exception 'POS repeated the alert'; end if;
  reset role;

  set local role authenticated;
  res := public.nohut_trendyol_live_view(d1, 'yonetici', 1, 'orders');
  if jsonb_array_length(res->'orders') <> 2 or (res->>'fresh')::boolean is not true then raise exception 'orders: %', res; end if;
  if public.nohut_trendyol_live_view(d1, 'yonetici', 1, 'orders', (res->>'rev')::bigint) ? 'orders' then
    raise exception 'an unchanged list is not sent again'; end if;
  res := public.nohut_trendyol_live_view(d1, 'yonetici', 1, 'reviews');
  if jsonb_array_length(res->'reviews') <> 2 then raise exception 'reviews: %', res; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
  if public.nohut_trendyol_live_view(d2, 'personel', 1, 'orders')->>'status' <> 'ok' then raise exception 'personel reads orders'; end if;
  if public.nohut_trendyol_live_view(d2, 'personel', 1, 'reviews')->>'status' <> 'forbidden' then raise exception 'reviews need reviews.view'; end if;
  reset role;
  if has_function_privilege('authenticated', 'public.nohut_trendyol_live_store(uuid,jsonb,jsonb,text)', 'execute')
    or has_function_privilege('anon', 'public.nohut_trendyol_live_begin(text,uuid)', 'execute') then
    raise exception 'server-only functions are exposed'; end if;
end $$;
rollback;
