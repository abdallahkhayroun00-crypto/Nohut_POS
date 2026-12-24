-- Synthetic tests: Avans ve alacak corrections, campaigns and customers on the order screen.
begin;
do $$
declare
  r1 uuid := 'f6000000-0000-4000-8000-000000000001';
  ep1 uuid := 'f6000000-0000-4000-8000-000000000011';
  boss uuid := 'f6000000-0000-4000-8000-000000000101';
  staff uuid := 'f6000000-0000-4000-8000-000000000102';
  other uuid := 'f6000000-0000-4000-8000-000000000103';
  d1 uuid := 'f6000000-0000-4000-8000-000000000201';
  d2 uuid := 'f6000000-0000-4000-8000-000000000202';
  d3 uuid := 'f6000000-0000-4000-8000-000000000203';
  s1 uuid := 'f6000000-0000-4000-8000-000000000301';
  s2 uuid := 'f6000000-0000-4000-8000-000000000302';
  s3 uuid := 'f6000000-0000-4000-8000-000000000303';
  e1 uuid := 'f6000000-0000-4000-8000-000000000401';
  e2 uuid := 'f6000000-0000-4000-8000-000000000402';
  c1 uuid := 'f6000000-0000-4000-8000-000000000501';
  c2 uuid := 'f6000000-0000-4000-8000-000000000502';
  today date := (now() at time zone 'Europe/Istanbul')::date;
  camp uuid := 'f6000000-0000-4000-8000-000000000801';
  ver uuid := 'f6000000-0000-4000-8000-000000000802';
  req constant text := 'f6000000-0000-4000-8000-000000000702';
  monday date := nohut_private.monday_of((now() at time zone 'Europe/Istanbul')::date);
  res jsonb;
  n integer;
  caught boolean;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.sync_migrations(restaurant_id, migration_id, authority_epoch, snapshot_revision, snapshot_seq, schema_version, manifest_sha256, status)
    values (r1, gen_random_uuid(), ep1, 1, 1, 1, repeat('a', 64), 'active');
  insert into nohut_private.sync_checkpoints(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner) values
    (boss, r1, 'syn_mboss', 1, 'Yönetici', true), (staff, r1, 'syn_mstaff', 2, 'Personel', false), (other, r1, 'syn_mother', null, 'Personel', false);
  perform nohut_private.enroll_device(boss, d1, s1, 'yonetici', 'Phone');
  perform nohut_private.enroll_device(staff, d2, s2, 'personel', 'Phone');
  perform nohut_private.enroll_device(other, d3, s3, 'personel', 'Phone');
  insert into nohut_private.user_grants(user_id, operation_id, granted_by)
    select u, op, boss from unnest(array['menu.view', 'shifts.self', 'payroll.self.view']) op, unnest(array[staff, other]) u;
  insert into nohut_private.employees(restaurant_id, employee_id, display_name, active, entity_version, source_revision, updated_at)
    values (r1, e1, 'Syn Boss', true, 1, 1, now()), (r1, e2, 'Syn Personel', true, 1, 1, now());
  insert into nohut_private.employee_source_ids(restaurant_id, local_id, employee_id) values (r1, 1, e1), (r1, 2, e2);


  -- 1. The person corrects an own row: day, amount, what and where.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
  set local role authenticated;
  perform public.nohut_staff_claim_save(d2, 'personel', 1, c1, 'masraf', today, 12250, 'Peynir', 'Hakmar');
  perform public.nohut_staff_claim_save(d2, 'personel', 1, c2, 'masraf', today - 3, 34039, 'Limon', 'A101');
  if public.nohut_staff_claim_edit(d2, 'personel', 1, c1, today - 1, 13250, 'Peynir ve süt', 'Şok')->>'status' <> 'ok' then raise exception 'edit'; end if;
  if public.nohut_staff_claim_edit(d2, 'personel', 1, c1, today - 1, 13250, 'Peynir ve süt', 'Şok')->>'status' <> 'ok' then raise exception 'same edit'; end if;
  res := public.nohut_staff_money_view(d2, 'personel', 1);
  if res->'claims'->0->>'amountCents' <> '13250' or res->'claims'->0->>'place' <> 'Şok' or res->'claims'->0->>'date' <> to_char(today - 1, 'YYYY-MM-DD')
    or res->'claims'->1->>'what' <> 'Limon' or res->'teamPayments' <> 'null'::jsonb or res->'teamReceived' <> 'null'::jsonb then raise exception 'own rows by day: %', res; end if;
  -- "Geri Al" by mistake: corrected and open again.
  perform public.nohut_staff_claim_decide(d2, 'personel', 1, c1, 'cancelled');
  if public.nohut_staff_claim_edit(d2, 'personel', 1, c1, today, 14000, 'Peynir', null, 'open')->>'status' <> 'ok' then raise exception 'reopen'; end if;
  -- "Aldım" by mistake: the person's own decision can be undone.
  perform public.nohut_staff_claim_decide(d2, 'personel', 1, c2, 'paid', 'Nakit');
  res := public.nohut_staff_money_view(d2, 'personel', 1);
  if not (select bool_or((x->>'byPerson')::boolean and x->>'state' = 'paid') from jsonb_array_elements(res->'claims') x) then raise exception 'byPerson: %', res; end if;
  perform public.nohut_staff_claim_edit(d2, 'personel', 1, c2, today - 3, 34039, 'Limon', 'A101', 'open');
  caught := false;
  begin perform public.nohut_staff_claim_edit(d2, 'personel', 1, c1, today + 1, 100, 'x'); exception when others then caught := true; end;
  if not caught then raise exception 'a future day must be refused'; end if;
  caught := false;
  begin perform public.nohut_staff_claim_edit(d2, 'personel', 1, c1, today, 100, 'x', null, 'paid'); exception when others then caught := true; end;
  if not caught then raise exception 'editing cannot pay'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', other, 'session_id', s3, 'aal', 'aal1')::text, true);
  if public.nohut_staff_claim_edit(d3, 'personel', 1, c1, today, 100, 'x')->>'status' <> 'not_found' then raise exception 'not another person''s row'; end if;

  -- 2. Yönetici pays the amount on the screen; then only Yönetici may reopen.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'session_id', s1, 'aal', 'aal1')::text, true);
  if public.nohut_staff_claim_decide(d1, 'yonetici', 1, c1, 'paid', 'Nakit', 12250)->>'status' <> 'changed' then raise exception 'old amount'; end if;
  if public.nohut_staff_claim_decide(d1, 'yonetici', 1, c1, 'paid', 'Nakit', 14000)->>'status' <> 'ok' then raise exception 'pay'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
  if public.nohut_staff_claim_edit(d2, 'personel', 1, c1, today, 99900, 'Peynir', null, 'open')->>'status' <> 'already_decided' then raise exception 'paid by Yönetici'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'session_id', s1, 'aal', 'aal1')::text, true);
  if public.nohut_staff_claim_edit(d1, 'yonetici', 1, c1, today, 14000, 'Peynir', null, 'open')->>'status' <> 'ok' then raise exception 'boss reopens'; end if;

  -- 3. "Aldım" that still waits is taken back once; a correction is accepted.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
  res := public.nohut_enqueue_command(d2, 'personel', 1, req::uuid, 'pay_received', jsonb_build_object(
    'weekStart', monday, 'paidOn', today, 'method', 'Nakit', 'kind', 'Avans', 'amountCents', 10000));
  if res->>'status' <> 'accepted' then raise exception 'pay_received: %', res; end if;
  res := public.nohut_staff_money_view(d2, 'personel', 1);
  if jsonb_array_length(res->'received') <> 1 or res->'received'->0->>'name' <> 'Syn Personel' then raise exception 'waiting: %', res; end if;
  if public.nohut_staff_received_cancel(d2, 'personel', 1, req)->>'status' <> 'ok'
    or public.nohut_staff_received_cancel(d2, 'personel', 1, req)->>'status' <> 'not_waiting' then raise exception 'take back'; end if;
  if jsonb_array_length(public.nohut_staff_money_view(d2, 'personel', 1)->'received') <> 0 then raise exception 'still listed'; end if;
  res := public.nohut_enqueue_command(d2, 'personel', 1, 'f6000000-0000-4000-8000-000000000703', 'pay_received', jsonb_build_object(
    'weekStart', monday, 'paidOn', today, 'method', 'Nakit', 'kind', 'Avans', 'amountCents', 5000, 'replaces', req, 'void', false));
  if res->>'status' <> 'accepted' then raise exception 'correction: %', res; end if;
  caught := false;
  begin perform public.nohut_enqueue_command(d2, 'personel', 1, 'f6000000-0000-4000-8000-000000000704', 'pay_received', jsonb_build_object(
    'weekStart', monday, 'paidOn', today, 'method', 'Nakit', 'kind', 'Avans', 'amountCents', 5000, 'void', true)); exception when others then caught := true; end;
  if not caught then raise exception 'void needs the row'; end if;
  reset role;
  perform nohut_private.staff_reminders(clock_timestamp());
  if not exists (select 1 from nohut_private.cloud_notifications where restaurant_id = r1 and title = 'Syn Personel “aldım” kaydını düzeltti · 50 ₺')
    or not exists (select 1 from nohut_private.cloud_notifications where restaurant_id = r1 and title = 'Syn Personel kaydını düzeltti · 132,50 ₺' and body like 'Eski tutar 122,50 ₺ · %Şok')
    or exists (select 1 from nohut_private.cloud_notifications where restaurant_id = r1 and notification_id = 'received:' || req) then raise exception 'alerts'; end if;

  -- 4. A corrected payment and its correction are not shown; Yönetici sees names.
  insert into nohut_private.payroll_payments(restaurant_id, payment_id, source_reference, employee_id, employee_name_at_record, week_start, paid_on, kind, method, cash_kurus, bank_kurus, amount_kurus, reverses_id, note, recorded_at, actor_label, entity_version, source_revision, updated_at)
    values (r1, 'f6000000-0000-4000-8000-000000000901', 'pp_' || req, e2, 'Syn Personel', monday, today, 'Avans', 'Nakit', 10000, 0, 10000, null, '', now(), 'Syn Personel (kendi bildirimi)', 1, 1, now()),
           (r1, 'f6000000-0000-4000-8000-000000000903', 'pp_f6000000-0000-4000-8000-000000000709', e2, 'Syn Personel', monday, today, 'Avans', 'Nakit', 7000, 0, 7000, null, '', now(), 'Syn Personel (kendi bildirimi)', 1, 1, now());
  insert into nohut_private.payroll_payments(restaurant_id, payment_id, source_reference, employee_id, employee_name_at_record, week_start, paid_on, kind, method, cash_kurus, bank_kurus, amount_kurus, reverses_id, note, recorded_at, actor_label, entity_version, source_revision, updated_at)
    values (r1, 'f6000000-0000-4000-8000-000000000902', 'pr_pp_' || req, e2, 'Syn Personel', monday, today, 'Düzeltme', 'Nakit', -10000, 0, -10000, 'f6000000-0000-4000-8000-000000000901', 'x', now(), 'Syn', 1, 1, now());
  -- An older Nohut POS would count the correction twice: no edit until it says so.
  if nohut_private.staff_payments(r1, null, today - 5)->0->>'requestId' is not null then raise exception 'old POS'; end if;
  insert into nohut_private.owner_projections(restaurant_id, kind, payload, updated_at) values (r1, 'ordering_menu', '{"payEdit":true}', now());
  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'session_id', s1, 'aal', 'aal1')::text, true);
  set local role authenticated;
  res := public.nohut_staff_money_view(d1, 'yonetici', 1);
  if jsonb_array_length(res->'teamPayments') <> 1 or res->'teamPayments'->0->>'name' <> 'Syn Personel' or res->'teamPayments'->0->>'amountCents' <> '7000'
    or res->'teamPayments'->0->>'requestId' <> 'f6000000-0000-4000-8000-000000000709'
    or jsonb_array_length(res->'teamReceived') <> 1 or res->'payments' <> '[]'::jsonb or res->'canReplace' <> 'true'::jsonb then raise exception 'team detail: %', res; end if;
  reset role;
  delete from nohut_private.owner_projections where restaurant_id = r1;

  -- 5. Order screen: campaign ids are the ones Nohut POS computes.
  if nohut_private.campaign_product_id('falafel-menu-250') <> -1603722672 or nohut_private.campaign_product_id('2li-menu-300') <> -1922437126
    or nohut_private.campaign_product_id('lubnan-geceleri-150') <> -1814064625 then raise exception 'campaign ids'; end if;
  insert into nohut_private.campaigns(restaurant_id, campaign_id, local_key, current_version_id, entity_version, source_revision, updated_at) values (r1, camp, 'syn-campaign', ver, 1, 1, now());
  insert into nohut_private.campaign_versions(restaurant_id, campaign_id, campaign_version_id, label_tr, price_kurus, active, items, content_sha256, entity_version, source_revision, updated_at)
    values (r1, camp, ver, 'Syn Menü', 25000, true, '["2 Falafel Dürüm", {"tr": "Ayran"}]', repeat('a', 64), 1, 1, now());
  insert into nohut_private.orders(restaurant_id, order_id, local_order_id, channel, opened_at, business_day, status, total_kurus, entity_version, source_revision, updated_at, paid_kurus, due_kurus, cancelled, customer_local_id)
    values (r1, gen_random_uuid(), '41', 'gel_al', now(), today, 'open', 5000, 1, 1, now(), 0, 5000, false, 7);
  set local role authenticated;
  res := public.nohut_staff_state(d1, 'yonetici')->'state';
  if (select x->'components'->1->>'name' from jsonb_array_elements(res->'localMenu') x where (x->>'id')::bigint = -170790938 and x->>'category' = 'campaign' and (x->>'price')::numeric = 250) is distinct from 'Ayran'
    or (res->'orders'->0->>'customerLocalId')::int <> 7 or not (res->'employees' @> '[{"name":"Syn Personel","localId":2}]') then raise exception 'state: %', res; end if;
  reset role;
  -- Nohut POS reported its own menu: that one is used.
  insert into nohut_private.owner_projections(restaurant_id, kind, payload, updated_at) values (r1, 'ordering_menu', '{"products":[]}', now());
  if nohut_private.campaign_menu(r1) <> '[]'::jsonb then raise exception 'the POS menu wins'; end if;
  if has_function_privilege('anon', 'public.nohut_staff_claim_edit(uuid,text,bigint,uuid,date,bigint,text,text,text)', 'execute')
    or has_function_privilege('anon', 'public.nohut_staff_claim_decide(uuid,text,bigint,uuid,text,text,bigint)', 'execute')
    or has_function_privilege('authenticated', 'nohut_private.staff_payments(uuid,bigint,date)', 'execute') then raise exception 'exposed'; end if;

  -- A part of a purchase: the rest stays open, sent twice is one part.
  declare
    c9 uuid := gen_random_uuid(); p9 uuid := gen_random_uuid();
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
    perform public.nohut_staff_claim_save(d2, 'personel', 1, c9, 'masraf', today, 22000, 'Yoğurt', 'A101');
    assert public.nohut_staff_claim_part(d2, 'personel', 1, c9, p9, 'Nakit', 10000, 22000)->>'status' = 'ok';
    assert public.nohut_staff_claim_part(d2, 'personel', 1, c9, p9, 'Nakit', 10000, 22000)->>'status' = 'ok';
    assert (select amount_kurus = 12000 and state = 'open' from nohut_private.staff_claims where claim_id = c9), 'rest is open';
    assert (select amount_kurus = 10000 and state = 'paid' and part_of = c9 and what = 'Yoğurt' from nohut_private.staff_claims where claim_id = p9), 'part is paid';
    assert public.nohut_staff_claim_part(d2, 'personel', 1, c9, gen_random_uuid(), 'Nakit', 100, 22000)->>'status' = 'changed', 'old amount';
    caught := false;
    begin perform public.nohut_staff_claim_part(d2, 'personel', 1, c9, gen_random_uuid(), 'Nakit', 12000, 12000); exception when others then caught := true; end;
    assert caught, 'all of it is not a part';
    assert exists (select 1 from nohut_private.cloud_notifications where notification_id = 'claim:' || p9 || ':received' and body like '%Kalan 120 ₺'), 'Yönetici hears it';
    perform set_config('request.jwt.claims', jsonb_build_object('sub', other, 'session_id', s3, 'aal', 'aal1')::text, true);
    assert public.nohut_staff_claim_part(d3, 'personel', 1, c9, gen_random_uuid(), 'Nakit', 100, 12000)->>'status' = 'not_found', 'not another person''s row';
    assert not has_function_privilege('anon', 'public.nohut_staff_claim_part(uuid,text,bigint,uuid,uuid,text,bigint,bigint)', 'execute');
  end;
end $$;
rollback;
