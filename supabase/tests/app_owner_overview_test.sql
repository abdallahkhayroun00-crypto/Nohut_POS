-- OwnerOverview read: dashboard.view required, tenant isolation, money from payments.
begin;
do $$
declare
  r1 uuid := 'c1111111-1111-4111-8111-111111111111';
  r2 uuid := 'c2222222-2222-4222-8222-222222222222';
  mgr uuid := 'c3333333-3333-4333-8333-333333333333';
  stf uuid := 'c4444444-4444-4444-8444-444444444444';
  dm uuid := 'c5555555-5555-4555-8555-555555555555';
  ds uuid := 'c6666666-6666-4666-8666-666666666666';
  sm uuid := 'c7777777-7777-4777-8777-777777777777';
  ss uuid := 'c8888888-8888-4888-8888-888888888888';
  o1 uuid := 'c9999999-9999-4999-8999-999999999991';
  o2 uuid := 'c9999999-9999-4999-8999-999999999992';
  o3 uuid := 'c9999999-9999-4999-8999-999999999993';
  day date := '2026-11-29';
  res jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1), (r2);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner, active)
  values (mgr, r1, 'mudur', 2, 'Yönetici', false, true), (stf, r1, 'garson', 3, 'Personel', false, true);
  insert into nohut_private.user_grants(user_id, operation_id, granted_by)
  select mgr, c.operation_id, mgr from nohut_private.operation_catalogue c where c.operation_id = 'dashboard.view';
  insert into nohut_private.orders(restaurant_id, order_id, local_order_id, channel, opened_at, closed_at, business_day, status, total_kurus, entity_version, source_revision, updated_at, paid_kurus, due_kurus)
  values (r1, o1, '1', 'masa', '2026-11-29 09:15+03', '2026-11-29 10:00+03', day, 'closed', 10000, 1, 1, now(), 10000, 0),
         (r1, o2, '2', 'trendyol', '2026-11-29 09:40+03', null, day, 'open', 5000, 1, 1, now(), 0, 5000),
         (r2, o3, '9', 'masa', '2026-11-29 09:00+03', '2026-11-29 09:30+03', day, 'closed', 777, 1, 1, now(), 777, 0);
  insert into nohut_private.payments(restaurant_id, order_id, payment_id, method, amount_kurus, recorded_at, entity_version, source_revision, updated_at, net_kurus)
  values (r1, o1, 'd1111111-1111-4111-8111-111111111111', 'nakit', 6000, now(), 1, 1, now(), 6000),
         (r1, o1, 'd2222222-2222-4222-8222-222222222222', 'kart', 4000, now(), 1, 1, now(), 4000),
         (r2, o3, 'd3333333-3333-4333-8333-333333333333', 'nakit', 777, now(), 1, 1, now(), 777);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mgr, 'aal', 'aal1', 'session_id', sm)::text, true);
  perform nohut_private.enroll_device(mgr, dm, sm, 'yonetici', 'Tablet');
  set local role authenticated;
  res := public.nohut_owner_overview(dm, 'yonetici', day);
  if res->>'status' <> 'ok' then raise exception 'overview: %', res; end if;
  if (res->'overview'->>'cashCents')::int <> 6000 or (res->'overview'->>'cardCents')::int <> 4000 then raise exception 'money: %', res; end if;
  if (res->'overview'->>'orderCount')::int <> 2 then raise exception 'other tenant leaked: %', res; end if;
  if jsonb_array_length(res->'overview'->'online') <> 1 or jsonb_array_length(res->'overview'->'openAccounts') <> 0 then raise exception 'split: %', res; end if;
  if (res->'overview'->'hourly'->>9)::int <> 2 then raise exception 'hourly (09 Istanbul): %', res->'overview'->'hourly'; end if;
  reset role;
  -- A user without dashboard.view is refused.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', stf, 'aal', 'aal1', 'session_id', ss)::text, true);
  perform nohut_private.enroll_device(stf, ds, ss, 'yonetici', 'Tablet');
  set local role authenticated;
  if public.nohut_owner_overview(ds, 'yonetici', day)->>'status' = 'ok' then raise exception 'staff read the dashboard'; end if;
  reset role;
  set local role anon;
  begin
    perform public.nohut_owner_overview(dm, 'yonetici', day);
    raise exception 'anon read';
  exception when insufficient_privilege then null;
  end;
  reset role;
end $$;
rollback;
select 'PASS: owner overview read' as result;
