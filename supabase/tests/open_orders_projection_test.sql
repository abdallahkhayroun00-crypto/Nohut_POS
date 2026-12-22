-- StaffState read: JWT identity only, tables.view required, no contact data, tenant isolation.
begin;
do $$
declare
  r1 uuid := 'a1111111-1111-4111-8111-111111111111';
  r2 uuid := 'a2222222-2222-4222-8222-222222222222';
  staff uuid := 'a3333333-3333-4333-8333-333333333333';
  other uuid := 'a4444444-4444-4444-8444-444444444444';
  dev uuid := 'a5555555-5555-4555-8555-555555555555';
  sess uuid := 'a6666666-6666-4666-8666-666666666666';
  tbl uuid := 'a7777777-7777-4777-8777-777777777777';
  ord uuid := 'a8888888-8888-4888-8888-888888888888';
  ord2 uuid := 'a9999999-9999-4999-8999-999999999999';
  bat uuid := 'b1111111-1111-4111-8111-111111111111';
  itm uuid := 'b2222222-2222-4222-8222-222222222222';
  prd uuid := 'b3333333-3333-4333-8333-333333333333';
  pv uuid := 'b4444444-4444-4444-8444-444444444444';
  res jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1), (r2);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner, active)
  values (staff, r1, 'deniz', 5, 'Personel', false, true), (other, r2, 'baska', 6, 'Personel', false, true);
  insert into nohut_private.user_grants(user_id, operation_id, granted_by)
  select staff, c.operation_id, staff from nohut_private.operation_catalogue c where c.operation_id in ('tables.view', 'menu.view');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'aal', 'aal1', 'session_id', sess)::text, true);
  perform nohut_private.enroll_device(staff, dev, sess, 'personel', 'Tel');
  insert into nohut_private.employees(restaurant_id,employee_id,display_name,active,entity_version,source_revision,updated_at)
  values (r1, 'b7777777-7777-4777-8777-777777777777', 'Synthetic employee', true, 1, 1, now());
  insert into nohut_private.employee_source_ids(restaurant_id,local_id,employee_id)
  values (r1, 5, 'b7777777-7777-4777-8777-777777777777');
  insert into nohut_private.pos_tables(restaurant_id, table_id, label, entity_version, source_revision, updated_at) values (r1, tbl, 'Masa 7', 1, 1, now());
  insert into nohut_private.products(restaurant_id, product_id, entity_version, source_revision, updated_at, local_id) values (r1, prd, 1, 1, now(), 42);
  insert into nohut_private.product_versions(restaurant_id, product_id, product_version_id, label_tr, price_kurus, content_sha256, entity_version, source_revision, updated_at, category_key)
  values (r1, prd, pv, 'Falafel', 12550, repeat('a', 64), 1, 1, now(), 'Dürüm');
  update nohut_private.products set current_version_id = pv where product_id = prd;
  insert into nohut_private.orders(restaurant_id, order_id, local_order_id, channel, table_id, opened_at, business_day, status, total_kurus, entity_version, source_revision, updated_at, paid_kurus, due_kurus)
  values (r1, ord, '101', 'masa', tbl, now(), current_date, 'open', 25100, 1, 1, now(), 0, 25100),
         (r2, ord2, '102', 'masa', null, now(), current_date, 'open', 999, 1, 1, now(), 0, 999);
  insert into nohut_private.orders(restaurant_id, order_id, local_order_id, channel, table_id, opened_at, business_day, status, total_kurus, entity_version, source_revision, updated_at, paid_kurus, due_kurus)
  values (r1, 'a8888888-8888-4888-8888-888888888889', '103', 'masa', tbl, now(), current_date, 'closed', 100, 1, 1, now(), 100, 0);
  insert into nohut_private.order_batches(restaurant_id, order_id, batch_id, created_at, entity_version, source_revision, updated_at, local_batch_id, staff_label_at_sale)
  values (r1, ord, bat, now(), 1, 1, now(), 1, 'Deniz');
  insert into nohut_private.order_items(restaurant_id, order_id, batch_id, item_id, product_id, product_version_id, sale_label, original_qty, qty, unit_price_kurus, entity_version, source_revision, updated_at, local_line_key, source_product_local_id)
  values (r1, ord, bat, itm, prd, pv, 'Falafel', 2, 2, 12550, 1, 1, now(), 'k1', 42);
  update nohut_private.order_items set customizations = '{"note":"Acılı","removed":["Soğan"],"components":[{"slot":0,"label":"Falafel Dürüm","removed":["Nane"],"note":"Acısız","price_kurus":100},{"slot":1,"label":"Çay"}]}' where item_id = itm;
  insert into nohut_private.guest_checks(restaurant_id, order_id, guest_id, local_id, label, allocated_kurus, paid_kurus, balance_kurus, entity_version, source_revision, updated_at)
  values (r1, ord, 'b8888888-8888-4888-8888-888888888888', 1, 'Kişi 1', 12550, 0, 12550, 1, 1, now());
  insert into nohut_private.guest_allocations(restaurant_id, order_id, guest_id, allocation_id, item_id, local_line_key, amount_kurus, entity_version, source_revision, updated_at)
  values (r1, ord, 'b8888888-8888-4888-8888-888888888888', 'b9999999-9999-4999-8999-999999999999', itm, 'k1', 12550, 1, 1, now());

  -- cloud_link_requests has forced RLS (rows only come from its RPCs); the
  -- plain migration-owner job cannot seed it directly, so check it as superuser.
  if (select rolsuper from pg_roles where rolname = current_user) then
    insert into nohut_private.cloud_link_requests(restaurant_id,user_id,username,client,requested_at)
    values (r1, 'b5555555-5555-4555-8555-555555555555', 'old_pending', 'personel', now() - interval '2 days'),
           (r2, 'b6666666-6666-4666-8666-666666666666', 'foreign_pending', 'personel', now());
    if jsonb_array_length(nohut_private.link_pending(r1)) <> 1 then raise exception 'stale request hidden or tenant crossed'; end if;
  end if;
  set local role authenticated;
  res := public.nohut_staff_state(dev, 'personel');
  if res->>'status' <> 'ok' then raise exception 'staff state: %', res; end if;
  if jsonb_array_length(res->'state'->'orders') <> 1 then raise exception 'must see only own restaurant order: %', res; end if;
  if (res->'state'->'orders'->0->>'totalCents')::int <> 25100 or (res->'state'->'orders'->0->>'table')::int <> 7 then raise exception 'order shape: %', res; end if;
  if (res->'state'->'orders'->0->'batches'->0->'lines'->0->>'price')::numeric <> 125.5 then raise exception 'line price: %', res; end if;
  if res->'state'->'orders'->0->'batches'->0->'lines'->0->>'note' <> 'Acılı'
    or res->'state'->'orders'->0->'batches'->0->'lines'->0->'removed' <> '["Soğan"]' then raise exception 'line details: %', res; end if;
  if res->'state'->'orders'->0->'batches'->0->'lines'->0->'components' <>
    '[{"name":"Falafel Dürüm","removed":["Nane"],"note":"Acısız"},{"name":"Çay","removed":[],"note":""}]' then raise exception 'menu parts: %', res; end if;
  if res->'state'->'orders'->0->'guestChecks'->0->'allocations' <> '[{"key": "k1", "cents": 12550}]' then raise exception 'shares: %', res; end if;
  if (res->'state'->'localMenu'->0->>'id')::int <> 42 then raise exception 'menu: %', res; end if;
  if res::text like '%phone%' then raise exception 'no contact data may be exposed'; end if;
  -- wrong device / client are refused, not served.
  if public.nohut_staff_state('c1111111-1111-4111-8111-111111111111', 'personel')->>'status' = 'ok' then raise exception 'foreign device served'; end if;
  if public.nohut_staff_state(dev, 'yonetici')->>'status' = 'ok' then raise exception 'wrong client served'; end if;
  reset role;
  -- anon is refused.
  set local role anon;
  begin
    perform public.nohut_staff_state(dev, 'personel');
    raise exception 'anon read';
  exception when insufficient_privilege then null;
  end;
  reset role;
end $$;
rollback;
select 'PASS: staff state read (JWT identity, tenant isolation, no contact data)' as result;


-- Gel-Al serviceMode is accepted (Paket/Yerinde only, Gel-Al only); contact data is not.
do $$
begin
  perform nohut_private.validate_command_payload('create_order',
    '{"expectedRevision":0,"source":"Gel-Al","table":null,"pickupChannel":"Tezgahtan","serviceMode":"Yerinde","customer":{"time":"12:30"},"lines":[{"productId":1,"qty":1}]}');
  begin
    perform nohut_private.validate_command_payload('create_order',
      '{"expectedRevision":0,"source":"Gel-Al","table":null,"serviceMode":"Kurye","lines":[{"productId":1,"qty":1}]}');
    raise exception 'bad service mode accepted';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform nohut_private.validate_command_payload('create_order',
      '{"expectedRevision":0,"source":"Masa","table":2,"serviceMode":"Paket","lines":[{"productId":1,"qty":1}]}');
    raise exception 'service mode on a table accepted';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform nohut_private.validate_command_payload('create_order',
      '{"expectedRevision":0,"source":"Gel-Al","table":null,"customer":{"time":"1","phone":"x"},"lines":[{"productId":1,"qty":1}]}');
    raise exception 'contact accepted';
  exception when sqlstate '22023' then null;
  end;
end $$;
select 'PASS: Gel-Al serviceMode accepted, contact refused' as result;
