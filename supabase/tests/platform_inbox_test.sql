-- Synthetic tests: the Yemeksepeti / Migros Yemek inbox. No real provider data.
begin;
do $$
declare
  r1 uuid := 'f6000000-0000-4000-8000-000000000001';
  r2 uuid := 'f6000000-0000-4000-8000-000000000002';
  boss uuid := 'f6000000-0000-4000-8000-000000000101';
  other uuid := 'f6000000-0000-4000-8000-000000000102';
  plain uuid := 'f6000000-0000-4000-8000-000000000103';
  d1 uuid := 'f6000000-0000-4000-8000-000000000201';
  d2 uuid := 'f6000000-0000-4000-8000-000000000202';
  d3 uuid := 'f6000000-0000-4000-8000-000000000203';
  s1 uuid := 'f6000000-0000-4000-8000-000000000301';
  s2 uuid := 'f6000000-0000-4000-8000-000000000302';
  s3 uuid := 'f6000000-0000-4000-8000-000000000303';
  o jsonb;
  res jsonb;
  mark text;
  caught boolean := false;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1), (r2);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner) values
    (boss, r1, 'syn_iboss', 1, 'Yönetici', true), (other, r2, 'syn_iother', 1, 'Yönetici', true), (plain, r1, 'syn_iplain', 2, 'Personel', false);
  perform nohut_private.enroll_device(boss, d1, s1, 'yonetici', 'Phone');
  perform nohut_private.enroll_device(other, d2, s2, 'yonetici', 'Phone');
  perform nohut_private.enroll_device(plain, d3, s3, 'personel', 'Phone');
  insert into nohut_private.platform_links(restaurant_id, provider, chain_id, store_id, enabled) values
    (r1, 'yemeksepeti', 'SYNCHAIN', 'syn1', true), (r1, 'migros', '1', '10', false), (r2, 'yemeksepeti', 'SYNCHAIN', 'syn2', true);
  begin
    insert into nohut_private.platform_links(restaurant_id, provider, chain_id, store_id) values (r2, 'migros', '1', '10');
  exception when unique_violation then caught := true; end;
  if not caught then raise exception 'one store belongs to one restaurant'; end if;

  o := jsonb_build_object('orderId', 'A1', 'orderNumber', '77', 'createdAt', now() - interval '2 minutes', 'eventAt', now() - interval '2 minutes',
    'status', 'Created', 'totalCents', 28000, 'customerNote', 'Acılı', 'customerName', 'Gizli Kişi', 'phone', '000', 'address', 'Gizli Sokak',
    'lines', jsonb_build_array(jsonb_build_object('name', 'Falafel Dürüm', 'qty', 2, 'unitPriceCents', 14000, 'removed', jsonb_build_array('Soğan'), 'secret', 'Gizli')));
  set local role service_role;
  res := public.nohut_platform_inbox_store('yemeksepeti', 'SYNCHAIN', 'syn1', jsonb_build_array(o));
  if res <> '{"status":"ok","stored":1,"unchanged":0,"invalid":0,"queued":1}' then raise exception 'first order: %', res; end if;
  res := public.nohut_platform_inbox_store('yemeksepeti', 'SYNCHAIN', 'syn1', jsonb_build_array(o, o));
  if res <> '{"status":"ok","stored":0,"unchanged":2,"invalid":0,"queued":0}' then raise exception 'a repeat changes nothing: %', res; end if;
  -- Unknown store, the wrong provider, and a link that is not switched on.
  if public.nohut_platform_inbox_store('yemeksepeti', 'SYNCHAIN', 'nope', jsonb_build_array(o))->>'status' <> 'unknown_store'
     or public.nohut_platform_inbox_store('migros', 'SYNCHAIN', 'syn1', jsonb_build_array(o))->>'status' <> 'unknown_store'
     or public.nohut_platform_inbox_store('migros', '1', '10', jsonb_build_array(o))->>'status' <> 'unknown_store' then
    raise exception 'only a linked store is served';
  end if;
  -- One bad order does not stop the others.
  res := public.nohut_platform_inbox_store('yemeksepeti', 'SYNCHAIN', 'syn1', jsonb_build_array(
    o || '{"orderId":"B1","totalCents":-5}', o || '{"orderId":"B2","createdAt":"yesterday"}', o || '{"orderId":"B3","status":"Magic"}',
    o || '{"orderId":"B4","lines":[{"name":"x","qty":"two"}]}', o || jsonb_build_object('orderId', 'B5', 'eventAt', now() + interval '1 day'), '7',
    o || '{"orderId":"B6","eventAt":"now"}',
    o || jsonb_build_object('orderId', 'A2', 'createdAt', now() - interval '2 hours')));
  if res <> '{"status":"ok","stored":1,"unchanged":0,"invalid":7,"queued":0}' then raise exception 'bad rows: %', res; end if;
  -- Accepted, delivered; a late "Created" and a reopened order are ignored.
  res := public.nohut_platform_inbox_store('yemeksepeti', 'SYNCHAIN', 'syn1', jsonb_build_array(
    o || jsonb_build_object('status', 'Picking', 'eventAt', now() - interval '1 minute', 'createdAt', now())));
  if (res->>'stored')::int <> 1 or (res->>'queued')::int <> 0 then raise exception 'update: %', res; end if;
  res := public.nohut_platform_inbox_store('yemeksepeti', 'SYNCHAIN', 'syn1', jsonb_build_array(o,
    o || jsonb_build_object('status', 'Delivered', 'eventAt', now() - interval '30 seconds'), o || jsonb_build_object('status', 'Picking', 'eventAt', now())));
  if (res->>'stored')::int <> 1 or (res->>'unchanged')::int <> 2 then raise exception 'order of events: %', res; end if;
  reset role;

  if exists (select 1 from nohut_private.platform_inbox where payload::text ~ 'Gizli|000"') then raise exception 'customer contact was stored'; end if;
  if (select count(*) from nohut_private.cloud_notifications where restaurant_id = r1) <> 1
     or not exists (select 1 from nohut_private.cloud_notifications where notification_id = 'yemeksepeti:A1:new'
       and title = 'Yemeksepeti · Yeni sipariş 77' and body like '2× Falafel Dürüm%Soğan%280,00 ₺%') then
    raise exception 'one alert with the details: %', (select jsonb_agg(to_jsonb(n)) from nohut_private.cloud_notifications n where restaurant_id = r1);
  end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'session_id', s1, 'aal', 'aal1')::text, true);
  set local role authenticated;
  res := public.nohut_platform_inbox_view(d1, 'yonetici', 1);
  if res->>'status' <> 'ok' or not exists (select 1 from jsonb_array_elements(res->'orders') x where x->>'packageId' = 'A1'
      and x->>'status' = 'Delivered' and x->>'source' = 'Yemeksepeti' and (x->>'createdAt')::timestamptz < now() - interval '1 minute') then
    raise exception 'view: %', res;
  end if;
  mark := res->>'rev';
  if public.nohut_platform_inbox_view(d1, 'yonetici', 1, mark) ? 'orders' then raise exception 'unchanged list is not sent again'; end if;
  begin
    caught := false;
    perform public.nohut_platform_inbox_store('yemeksepeti', 'SYNCHAIN', 'syn1', '[]');
  exception when insufficient_privilege then caught := true; end;
  if not caught then raise exception 'a phone cannot write orders'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', other, 'session_id', s2, 'aal', 'aal1')::text, true);
  if jsonb_array_length(public.nohut_platform_inbox_view(d2, 'yonetici', 1)->'orders') <> 0 then raise exception 'another restaurant sees nothing'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', plain, 'session_id', s3, 'aal', 'aal1')::text, true);
  if public.nohut_platform_inbox_view(d3, 'personel', 1)->>'status' <> 'forbidden' then raise exception 'online.view is required'; end if;
  reset role;
end $$;
rollback;
