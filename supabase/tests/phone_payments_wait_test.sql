-- Synthetic tests: a phone payment with Nohut POS off waits, is shown on the
-- order for everyone, and is over once the POS has uploaded it.
begin;
do $$
declare
  r1 uuid := 'f9000000-0000-4000-8000-000000000001';
  ep1 uuid := 'f9000000-0000-4000-8000-000000000011';
  staff uuid := 'f9000000-0000-4000-8000-000000000102';
  d2 uuid := 'f9000000-0000-4000-8000-000000000202';
  s2 uuid := 'f9000000-0000-4000-8000-000000000302';
  e2 uuid := 'f9000000-0000-4000-8000-000000000402';
  pay jsonb := '{"expectedRevision":0,"orderId":7,"action":"pay","method":"Kart","amountCents":14500,"confirmed":true,"printReceipt":false}';
  c nohut_private.commands;
  w jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.sync_migrations(restaurant_id, migration_id, authority_epoch, snapshot_revision, snapshot_seq, schema_version, manifest_sha256, status)
    values (r1, gen_random_uuid(), ep1, 1, 1, 1, repeat('a', 64), 'active');
  insert into nohut_private.sync_checkpoints(restaurant_id, authority_epoch, last_acked_seq, last_acked_revision) values (r1, ep1, 7, 50);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner)
    values (staff, r1, 'syn_wpay', 2, 'Personel', false);
  perform nohut_private.enroll_device(staff, d2, s2, 'personel', 'Phone');
  insert into nohut_private.user_grants(user_id, operation_id, granted_by)
    select staff, op, staff from unnest(array['tables.view', 'payments.take', 'orders.release', 'orders.edit']) op;
  insert into nohut_private.employees(restaurant_id, employee_id, display_name, active, entity_version, source_revision, updated_at)
    values (r1, e2, 'Syn Personel', true, 1, 1, now());
  insert into nohut_private.employee_source_ids(restaurant_id, local_id, employee_id) values (r1, 2, e2);

  assert nohut_private.enqueue_command(staff, s2, d2, 'personel', 1, 'f9000000-0000-4000-8000-000000000501', 'record_payment', pay::text) = 'accepted';
  assert nohut_private.enqueue_command(staff, s2, d2, 'personel', 1, 'f9000000-0000-4000-8000-000000000502', 'close_order',
    '{"expectedRevision":0,"orderId":7,"action":"close"}') = 'accepted';
  assert nohut_private.enqueue_command(staff, s2, d2, 'personel', 1, 'f9000000-0000-4000-8000-000000000503', 'record_payment',
    '{"expectedRevision":0,"orderId":7,"action":"discount","percent":10,"reason":""}') = 'accepted';
  -- The same payment sent again is one payment.
  assert nohut_private.enqueue_command(staff, s2, d2, 'personel', 1, 'f9000000-0000-4000-8000-000000000501', 'record_payment', pay::text) = 'duplicate';
  assert (select expires_at - issued_at = interval '7 days' from nohut_private.commands where request_id like 'f9%501'), 'payment waits';
  assert (select expires_at - issued_at = interval '7 days' from nohut_private.commands where request_id like 'f9%502'), 'Kapat waits';
  assert (select expires_at - issued_at = interval '15 minutes' from nohut_private.commands where request_id like 'f9%503'), 'a discount does not';

  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
  set local role authenticated;
  w := public.nohut_staff_state(d2, 'personel')->'state'->'waitingOrders';
  reset role;
  assert jsonb_array_length(w) = 2 and w->0->>'amountCents' = '14500' and w->0->>'method' = 'Kart' and w->0->>'state' = 'waiting'
    and w->0->>'by' = 'Syn Personel' and w->1->>'action' = 'close', w::text;

  -- The phone renewed its sign-in before the POS opened: still authorised.
  -- Losing the right to take payments is not.
  select * into c from nohut_private.commands where request_id like 'f9%501';
  assert nohut_private.command_still_authorized(r1, c.envelope), 'live session';
  update nohut_private.sessions set revoked_at = now() where session_id = s2;
  assert nohut_private.command_still_authorized(r1, c.envelope), 'renewed session';
  assert not nohut_private.command_still_authorized(r1, jsonb_set(jsonb_set(c.envelope, '{action_type}', '"edit_order_line"'), '{operation}', '"orders.edit"')),
    'only waiting actions';
  delete from nohut_private.user_grants where user_id = staff and operation_id = 'payments.take';
  assert not nohut_private.command_still_authorized(r1, c.envelope), 'right taken away';

  -- Recorded by the POS, not uploaded: still counted. Uploaded: over.
  update nohut_private.commands set state = 'confirmed', result = '{"state":"confirmed","revision":60}' where request_id like 'f9%501';
  assert nohut_private.waiting_orders(r1)->0->>'state' = 'waiting';
  update nohut_private.sync_checkpoints set last_acked_revision = 60 where restaurant_id = r1;
  assert jsonb_array_length(nohut_private.waiting_orders(r1)) = 1, 'uploaded';
  -- Refused: named with its reason.
  update nohut_private.commands set state = 'rejected', result = '{"state":"rejected","message":"Veriler değişti"}' where request_id like 'f9%502';
  w := nohut_private.waiting_orders(r1);
  assert w->0->>'state' = 'refused' and w->0->>'message' = 'Veriler değişti', w::text;
  assert not has_function_privilege('authenticated', 'nohut_private.waiting_orders(uuid)', 'execute');
end $$;
rollback;
