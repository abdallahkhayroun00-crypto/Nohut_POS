-- Mirror order read: JWT identity only, windows client only, tables.view + sales.view,
-- tenant isolation, window bound, payments/refunds in Windows shape, no contact data.
begin;
do $$
declare
  r1 uuid := 'c1111111-1111-4111-8111-111111111111';
  r2 uuid := 'c2222222-2222-4222-8222-222222222222';
  owner uuid := 'c3333333-3333-4333-8333-333333333333';
  weak uuid := 'c4444444-4444-4444-8444-444444444444';
  foreign_u uuid := 'c5555555-5555-4555-8555-555555555555';
  dev uuid := 'c6666666-6666-4666-8666-666666666666';
  dev2 uuid := 'c6666666-6666-4666-8666-666666666667';
  sess uuid := 'c7777777-7777-4777-8777-777777777777';
  sess2 uuid := 'c7777777-7777-4777-8777-777777777778';
  ord_open uuid := 'c8888888-8888-4888-8888-888888888881';
  ord_closed uuid := 'c8888888-8888-4888-8888-888888888882';
  ord_old uuid := 'c8888888-8888-4888-8888-888888888883';
  ord_other uuid := 'c8888888-8888-4888-8888-888888888884';
  pay uuid := 'c9999999-9999-4999-8999-999999999991';
  ref uuid := 'c9999999-9999-4999-8999-999999999992';
  res jsonb; o jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1), (r2);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner, active)
  values (owner, r1, 'sahip', 1, 'Yönetici', false, true), (weak, r1, 'zayif', 2, 'Personel', false, true), (foreign_u, r2, 'baska', 3, 'Yönetici', false, true);
  insert into nohut_private.user_grants(user_id, operation_id, granted_by)
  select owner, c.operation_id, owner from nohut_private.operation_catalogue c where c.operation_id in ('tables.view','sales.view','menu.view');
  insert into nohut_private.user_grants(user_id, operation_id, granted_by)
  select weak, c.operation_id, weak from nohut_private.operation_catalogue c where c.operation_id in ('tables.view');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', owner, 'aal', 'aal1', 'session_id', sess)::text, true);
  perform nohut_private.enroll_device(owner, dev, sess, 'windows', 'PC2');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', weak, 'aal', 'aal1', 'session_id', sess2)::text, true);
  perform nohut_private.enroll_device(weak, dev2, sess2, 'windows', 'PC3');

  insert into nohut_private.employees(restaurant_id, employee_id, display_name, active, entity_version, source_revision, updated_at)
  values (r1, 'd1111111-1111-4111-8111-111111111111', 'Deniz', true, 1, 1, now()),
         (r2, 'd2222222-2222-4222-8222-222222222222', 'Gizli', true, 1, 1, now());
  insert into nohut_private.employee_source_ids(restaurant_id, local_id, employee_id, local_role)
  values (r1, 5, 'd1111111-1111-4111-8111-111111111111', 'Personel'),
         (r2, 6, 'd2222222-2222-4222-8222-222222222222', 'Personel');
  insert into nohut_private.orders(restaurant_id, order_id, local_order_id, channel, opened_at, closed_at, business_day, status, total_kurus, entity_version, source_revision, updated_at, paid_kurus, due_kurus, cancelled)
  values (r1, ord_open, '1', 'gel_al', now(), null, current_date, 'open', 5000, 1, 7, now(), 0, 5000, false),
         (r1, ord_closed, '2', 'gel_al', now(), now(), current_date, 'closed', 10000, 1, 9, now(), 10000, 0, false),
         (r1, ord_old, '3', 'gel_al', now() - interval '40 days', now() - interval '40 days', current_date - 40, 'closed', 777, 1, 3, now(), 777, 0, false),
         (r2, ord_other, '4', 'gel_al', now(), null, current_date, 'open', 999, 1, 1, now(), 0, 999, false);
  insert into nohut_private.payments(restaurant_id, order_id, payment_id, method, amount_kurus, recorded_at, entity_version, source_revision, updated_at)
  values (r1, ord_closed, pay, 'kart', 10000, now(), 1, 9, now());
  insert into nohut_private.payment_refunds(restaurant_id, order_id, payment_id, refund_id, amount_kurus, recorded_at, entity_version, source_revision, updated_at)
  values (r1, ord_closed, pay, ref, 1500, now(), 1, 9, now());

  perform set_config('request.jwt.claims', jsonb_build_object('sub', owner, 'aal', 'aal1', 'session_id', sess)::text, true);
  set local role authenticated;
  res := public.nohut_mirror_orders(dev, 'windows', current_date - 7, current_date);
  if res->>'status' <> 'ok' then raise exception 'mirror: %', res; end if;
  if jsonb_array_length(res->'state'->'orders') <> 2 then raise exception 'open + in-window closed only, own tenant: %', res; end if;
  if (res->>'sourceRevision')::int <> 9 then raise exception 'source revision: %', res; end if;
  select x into o from jsonb_array_elements(res->'state'->'orders') x where x->>'id' = '2';
  if o->'payments'->0->>'method' <> 'Kart' or (o->'payments'->0->>'amount')::numeric <> 100 then raise exception 'payment shape: %', o; end if;
  if (o->'payments'->0->'refunds'->0->>'amount')::numeric <> 15 then raise exception 'refund shape: %', o; end if;
  if o ? '_windowsTotals' then raise exception 'transient serializer field leaked: %', o; end if;
  if jsonb_array_length(res->'state'->'employees') <> 1 or (res->'state'->'employees'->0->>'id')::int <> 5 then raise exception 'employees: %', res; end if;
  if res::text like '%Gizli%' then raise exception 'foreign employee leaked'; end if;
  if res::text ilike '%phone%' then raise exception 'no contact data'; end if;
  if public.nohut_mirror_orders(dev, 'personel', current_date - 7, current_date)->>'status' = 'ok' then raise exception 'wrong client served'; end if;
  if public.nohut_mirror_orders(dev, 'windows', current_date - 100, current_date)->>'status' <> 'invalid_window' then raise exception 'window not bounded'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', weak, 'aal', 'aal1', 'session_id', sess2)::text, true);
  if public.nohut_mirror_orders(dev2, 'windows', current_date - 7, current_date)->>'status' = 'ok' then raise exception 'sales.view not enforced'; end if;
  reset role;
  set local role anon;
  begin
    perform public.nohut_mirror_orders(dev, 'windows', current_date - 7, current_date);
    raise exception 'anon read';
  exception when insufficient_privilege then null;
  end;
  reset role;
end $$;
rollback;
