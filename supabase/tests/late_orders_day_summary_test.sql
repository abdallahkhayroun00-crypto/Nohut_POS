-- Synthetic tests: late orders, orders that wait for the POS, end of day.
begin;
do $$
declare
  r1 uuid := 'fa000000-0000-4000-8000-000000000001';
  ep1 uuid := 'fa000000-0000-4000-8000-000000000011';
  staff uuid := 'fa000000-0000-4000-8000-000000000102';
  d2 uuid := 'fa000000-0000-4000-8000-000000000202';
  s2 uuid := 'fa000000-0000-4000-8000-000000000302';
  e2 uuid := 'fa000000-0000-4000-8000-000000000402';
  noon timestamptz := ((now() at time zone 'Europe/Istanbul')::date + time '12:00') at time zone 'Europe/Istanbul';
  today date := (now() at time zone 'Europe/Istanbul')::date;
  line jsonb := '{"productId":7,"expectedPriceCents":14500,"qty":2,"note":"","removed":[]}';
  c nohut_private.commands;
  w jsonb;
  b text;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.sync_migrations(restaurant_id, migration_id, authority_epoch, snapshot_revision, snapshot_seq, schema_version, manifest_sha256, status)
    values (r1, gen_random_uuid(), ep1, 1, 1, 1, repeat('a', 64), 'active');
  insert into nohut_private.sync_checkpoints(restaurant_id, authority_epoch, last_acked_seq, last_acked_revision) values (r1, ep1, 7, 50);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner)
    values (staff, r1, 'syn_wnew', 2, 'Personel', false);
  perform nohut_private.enroll_device(staff, d2, s2, 'personel', 'Phone');
  insert into nohut_private.user_grants(user_id, operation_id, granted_by)
    select staff, op, staff from unnest(array['tables.view', 'payments.take', 'orders.create']) op;
  insert into nohut_private.employees(restaurant_id, employee_id, display_name, active, entity_version, source_revision, updated_at)
    values (r1, e2, 'Syn Personel', true, 1, 1, now());
  insert into nohut_private.employee_source_ids(restaurant_id, local_id, employee_id) values (r1, 2, e2);

  -- 1. Late orders.
  insert into nohut_private.orders(restaurant_id, order_id, local_order_id, channel, opened_at, business_day, daily_number, status, total_kurus, paid_kurus, due_kurus,
      entity_version, source_revision, updated_at, delivered_at, service_started_at)
    values (r1, gen_random_uuid(), '71', 'gel_al', noon, today, 1, 'open', 14500, 0, 14500, 1, 1, now(), null, null),
           (r1, gen_random_uuid(), '72', 'gel_al', noon, today, 2, 'open', 10000, 10000, 0, 1, 1, now(), null, null),
           (r1, gen_random_uuid(), '73', 'gel_al', noon, today, 3, 'open', 20000, 0, 20000, 1, 1, now(), noon, null);
  assert nohut_private.late_orders(noon + interval '19 minutes') = 0, 'not yet';
  assert nohut_private.late_orders(noon + interval '21 minutes') = 1, 'unpaid and not delivered only';
  assert nohut_private.late_orders(noon + interval '22 minutes') = 0, 'once';
  assert exists (select 1 from nohut_private.cloud_notifications where restaurant_id = r1 and category = 'order.late'
    and title = 'Sipariş gecikti · Gel-Al #1' and body = '21 dk · 145 ₺'), 'text';
  update nohut_private.orders set service_started_at = noon + interval '30 minutes' where restaurant_id = r1 and local_order_id = '71';
  assert nohut_private.late_orders(noon + interval '40 minutes') = 0, 'new products start the clock again';
  assert nohut_private.late_orders(noon + interval '51 minutes') = 1, 'and can be late again';
  assert nohut_private.late_orders(noon + interval '10 hours') = 0, 'an old open bill is no alarm';

  -- 2. New orders wait for the POS.
  assert nohut_private.enqueue_command(staff, s2, d2, 'personel', 1, 'fa000000-0000-4000-8000-000000000501', 'create_order',
    jsonb_build_object('expectedRevision', 0, 'source', 'Gel-Al', 'table', null, 'customer', jsonb_build_object('name', 'Ayşe'), 'lines', jsonb_build_array(line))::text) = 'accepted';
  assert nohut_private.enqueue_command(staff, s2, d2, 'personel', 1, 'fa000000-0000-4000-8000-000000000502', 'add_order_items',
    jsonb_build_object('expectedRevision', 0, 'source', 'Gel-Al', 'table', null, 'orderId', 71, 'lines', jsonb_build_array(line))::text) = 'accepted';
  assert (select bool_and(expires_at - issued_at = interval '7 days') from nohut_private.commands where restaurant_id = r1), 'both wait';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
  set local role authenticated;
  w := public.nohut_staff_state(d2, 'personel')->'state'->'waitingOrders';
  reset role;
  assert jsonb_array_length(w) = 2, w::text;
  assert (select bool_or(x->>'action' = 'create' and x->>'customerName' = 'Ayşe' and x->>'state' = 'waiting' and x->'lines'->0->>'qty' = '2') from jsonb_array_elements(w) x)
    and (select bool_or(x->>'action' = 'add' and x->>'orderId' = '71' and x->>'by' = 'Syn Personel') from jsonb_array_elements(w) x), w::text;
  select * into c from nohut_private.commands where request_id like 'fa%501';
  update nohut_private.sessions set revoked_at = now() where session_id = s2;
  assert nohut_private.command_still_authorized(r1, c.envelope), 'renewed session';
  -- Saved but not uploaded: still shown. Uploaded: over.
  update nohut_private.commands set state = 'confirmed', result = '{"state":"confirmed","revision":60}' where request_id like 'fa%501';
  assert jsonb_array_length(nohut_private.waiting_new_orders(r1)) = 2;
  update nohut_private.sync_checkpoints set last_acked_revision = 60 where restaurant_id = r1;
  assert jsonb_array_length(nohut_private.waiting_new_orders(r1)) = 1, 'uploaded';
  -- Refused at once: the sender was told. Refused later: everyone sees it.
  update nohut_private.commands set state = 'rejected', result = '{"state":"rejected","message":"Hesap kapalı"}' where request_id like 'fa%502';
  assert (select answered_at is not null from nohut_private.commands where request_id like 'fa%502');
  assert jsonb_array_length(nohut_private.waiting_new_orders(r1)) = 0, 'told at once';
  update nohut_private.commands set answered_at = issued_at + interval '3 hours' where request_id like 'fa%502';
  w := nohut_private.waiting_new_orders(r1);
  assert w->0->>'state' = 'refused' and w->0->>'message' = 'Hesap kapalı', w::text;
  assert not has_function_privilege('authenticated', 'nohut_private.waiting_new_orders(uuid)', 'execute');

  -- 3. End of day: the POS event gets the figures, and again when sent again.
  insert into nohut_private.payments(restaurant_id, order_id, payment_id, method, amount_kurus, net_kurus, recorded_at, entity_version, source_revision, updated_at)
    select r1, order_id, gen_random_uuid(), 'nakit', 10000, 10000, noon, 1, 1, now() from nohut_private.orders where restaurant_id = r1 and local_order_id = '72';
  insert into nohut_private.orders(restaurant_id, order_id, local_order_id, channel, opened_at, business_day, status, total_kurus, entity_version, source_revision, updated_at)
    values (r1, gen_random_uuid(), 't1', 'trendyol', noon, today, 'Delivered', 30000, 1, 1, now()),
           (r1, gen_random_uuid(), 't2', 'trendyol', noon, today, 'Cancelled', 90000, 1, 1, now());
  perform nohut_private.apply_notifications_projection(r1, 5, jsonb_build_object('items', jsonb_build_array(jsonb_build_object('id', 'daily:' || today,
    'category', 'report.daily', 'severity', 'info', 'requiredPermission', 'sales.view', 'clients', jsonb_build_array('windows', 'yonetici'),
    'title', 'Gün Sonu Raporunuz Hazır', 'body', 'x', 'createdAt', now()))));
  select title || E'\n' || body into b from nohut_private.cloud_notifications where restaurant_id = r1 and notification_id = 'daily:' || today;
  assert b = 'Gün sonu özeti · ' || nohut_private.day_text(today) || E'\nSatış 745 ₺ · 4 sipariş\nNakit 100 ₺\nKart 0 ₺\nOnline 300 ₺ · 1 sipariş\nÖdenmemiş 345 ₺ · 2 sipariş', b;
  assert nohut_private.late_day_summary(noon + interval '11 hours 50 minutes') = 0, 'already sent by the POS';
  delete from nohut_private.cloud_notifications where restaurant_id = r1 and notification_id like 'daily:%';
  assert nohut_private.late_day_summary(noon + interval '11 hours') = 0, 'the POS may still send it';
  assert nohut_private.late_day_summary(noon + interval '11 hours 50 minutes') = 1, 'POS off: the cloud sends it';
end $$;
rollback;
