-- Synthetic tests: reminders without the POS, Avans / alacak, month orders, own name.
begin;
do $$
declare
  r1 uuid := 'f5000000-0000-4000-8000-000000000001';
  ep1 uuid := 'f5000000-0000-4000-8000-000000000011';
  boss uuid := 'f5000000-0000-4000-8000-000000000101';
  staff uuid := 'f5000000-0000-4000-8000-000000000102';
  other uuid := 'f5000000-0000-4000-8000-000000000103';
  d1 uuid := 'f5000000-0000-4000-8000-000000000201';
  d2 uuid := 'f5000000-0000-4000-8000-000000000202';
  d3 uuid := 'f5000000-0000-4000-8000-000000000203';
  s1 uuid := 'f5000000-0000-4000-8000-000000000301';
  s2 uuid := 'f5000000-0000-4000-8000-000000000302';
  s3 uuid := 'f5000000-0000-4000-8000-000000000303';
  e1 uuid := 'f5000000-0000-4000-8000-000000000401';
  e2 uuid := 'f5000000-0000-4000-8000-000000000402';
  c1 uuid := 'f5000000-0000-4000-8000-000000000501';
  c2 uuid := 'f5000000-0000-4000-8000-000000000502';
  today date := (now() at time zone 'Europe/Istanbul')::date;
  night timestamptz := ((now() at time zone 'Europe/Istanbul')::date + time '23:05') at time zone 'Europe/Istanbul';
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
    (boss, r1, 'syn_rboss', 1, 'Yönetici', true), (staff, r1, 'syn_rstaff', 2, 'Personel', false), (other, r1, 'syn_rother', null, 'Personel', false);
  perform nohut_private.enroll_device(boss, d1, s1, 'yonetici', 'Phone');
  perform nohut_private.enroll_device(staff, d2, s2, 'personel', 'Phone');
  perform nohut_private.enroll_device(other, d3, s3, 'personel', 'Phone');
  insert into nohut_private.user_grants(user_id, operation_id, granted_by)
    select u, op, boss from unnest(array['menu.view', 'shifts.self', 'payroll.self.view']) op, unnest(array[staff, other]) u;
  insert into nohut_private.employees(restaurant_id, employee_id, display_name, active, entity_version, source_revision, updated_at)
    values (r1, e1, 'Syn Boss', true, 1, 1, now()), (r1, e2, 'Syn Personel', true, 1, 1, now());
  insert into nohut_private.employee_source_ids(restaurant_id, local_id, employee_id) values (r1, 1, e1), (r1, 2, e2);

  if nohut_private.tl(293667) <> '2.936,67 ₺' or nohut_private.tl(123456700) <> '1.234.567 ₺' or nohut_private.hours_text(1762) <> '29 sa 22 dk' then
    raise exception 'texts: % %', nohut_private.tl(293667), nohut_private.hours_text(1762); end if;

  -- 1. Çıkış after 23:00
  insert into nohut_private.shifts(restaurant_id, shift_id, employee_id, employee_label, started_at, source, source_revision, break_minutes, created_at, local_updated_at)
    values (r1, 'mw_syn', e2, 'Syn Personel', night - interval '11 hours', 'manual', 1, 0, night - interval '11 hours', night - interval '11 hours');
  perform nohut_private.staff_reminders(night - interval '10 minutes');
  if exists (select 1 from nohut_private.cloud_notifications where restaurant_id = r1 and notification_id like 'checkout:%') then
    raise exception 'too early'; end if;
  perform nohut_private.staff_reminders(night);
  perform nohut_private.staff_reminders(night + interval '1 hour');
  select count(*) into n from nohut_private.cloud_notifications where restaurant_id = r1 and notification_id like 'checkout:2:%'
    and recipient_employee_local_id = 2 and body like 'Giriş 12:05.%';
  if n <> 1 then raise exception 'one checkout reminder, got %', n; end if;
  -- Its owner gets it with Varım off.
  insert into nohut_private.app_push_subs(endpoint, user_id, device_id, session_id, client, p256dh, auth)
    values ('https://web.push.apple.com/syn-r', staff, d2, s2, 'personel', 'k', 'a');
  res := nohut_private.app_push_claim(r1);
  if jsonb_array_length(res->'messages') <> 1 then raise exception 'personal push: %', res; end if;

  -- A Çıkış that still waits for the POS is a Çıkış.
  delete from nohut_private.app_push_outbox where restaurant_id = r1;
  delete from nohut_private.cloud_notifications where restaurant_id = r1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
  set local role authenticated;
  res := public.nohut_enqueue_command(d2, 'personel', 1, 'f5000000-0000-4000-8000-000000000601', 'work_save', jsonb_build_object('action', 'work_save',
    'id', 'mw_syn', 'expectedUpdatedAt', '2026-01-01T00:00:00Z', 'date', today, 'start', '12:05', 'end', '22:50'));
  if res->>'status' <> 'accepted' then raise exception 'work_save: %', res; end if;
  res := public.nohut_enqueue_command(d2, 'personel', 1, 'f5000000-0000-4000-8000-000000000602', 'week_submit',
    jsonb_build_object('action', 'week_submit', 'weekStart', monday));
  if res->>'status' <> 'accepted' then raise exception 'week_submit: %', res; end if;
  res := public.nohut_enqueue_command(d2, 'personel', 1, 'f5000000-0000-4000-8000-000000000603', 'profile_name', '{"name":"Yeni İsim"}');
  if res->>'status' <> 'accepted' then raise exception 'profile_name: %', res; end if;
  caught := false;
  begin perform public.nohut_enqueue_command(d2, 'personel', 1, 'f5000000-0000-4000-8000-000000000604', 'profile_name', '{"name":" "}');
  exception when others then caught := true; end;
  if not caught then raise exception 'an empty name must be refused'; end if;
  reset role;
  perform nohut_private.staff_reminders(greatest(night, clock_timestamp()));
  if exists (select 1 from nohut_private.cloud_notifications where restaurant_id = r1 and notification_id like 'checkout:%') then
    raise exception 'a waiting Çıkış must stop the reminder'; end if;
  -- 2. week sent
  perform nohut_private.staff_reminders(clock_timestamp());
  perform nohut_private.staff_reminders(clock_timestamp());
  select count(*) into n from nohut_private.cloud_notifications where restaurant_id = r1 and required_permission = 'shifts.manage'
    and notification_id = 'tsw:2:' || monday || ':0' and title = 'Syn Personel haftalık mesaisini gönderdi';
  if n <> 1 then raise exception 'week sent alert: %', n; end if;

  -- 3. Monday
  insert into nohut_private.weekly_workforce_summaries(restaurant_id, employee_id, employee_local_id, employee_name, week_start, week_end,
      submission_status, worked_minutes, planned_minutes, payroll_eligible, pay_type, rate_kurus, earned_kurus, paid_kurus, advance_kurus, overpaid_kurus,
      remaining_kurus, missing_rate_minutes, rate_complete, financial_status, review_status, due_date, overdue, legacy, as_of_day, calculated_at, source_revision)
    values (r1, e2, 2, 'Syn Personel', monday - 7, monday - 1, 'Taslak', 1762, 0, true, 'Saatlik', 10000, 293667, 0, 0, 0, 293667, 0, true,
      'Ödenmedi', 'Belirtilmedi', monday, false, false, monday, now(), 1);
  perform nohut_private.staff_reminders((monday + time '09:30') at time zone 'Europe/Istanbul');
  if exists (select 1 from nohut_private.cloud_notifications where restaurant_id = r1 and notification_id like 'weeksum:%') then
    raise exception 'Monday 10:00, not before'; end if;
  perform nohut_private.staff_reminders((monday + time '10:01') at time zone 'Europe/Istanbul');
  select count(*) into n from nohut_private.cloud_notifications where restaurant_id = r1 and (
    notification_id = 'weeksum:' || (monday - 7) and body like 'Syn Personel: 29 sa 22 dk · 2.936,67 ₺ · Ödenmedi%Nakit veya IBAN%'
    or notification_id = 'myweek:2:' || (monday - 7) and recipient_employee_local_id = 2 and body like '%henüz göndermediniz.');
  if n <> 2 then raise exception 'Monday summaries: %', n; end if;

  -- 4. Avans ve alacak
  set local role authenticated;
  res := public.nohut_staff_claim_save(d2, 'personel', 1, c1, 'masraf', today, 45050, ' Domates ve maydanoz ', 'Pazar');
  res := public.nohut_staff_claim_save(d2, 'personel', 1, c1, 'masraf', today, 45050, 'Domates ve maydanoz', 'Pazar');
  res := public.nohut_staff_claim_save(d2, 'personel', 1, c2, 'avans', today, 100000, 'Kira');
  res := public.nohut_staff_money_view(d2, 'personel', 1);
  if jsonb_array_length(res->'claims') <> 2 or res->'team' <> 'null'::jsonb or (res->>'manage')::boolean then raise exception 'own money: %', res; end if;
  caught := false;
  begin perform public.nohut_staff_claim_decide(d2, 'personel', 1, c1, 'rejected'); exception when insufficient_privilege then caught := true; end;
  if not caught then raise exception 'Personel cannot reject'; end if;
  -- "Parayı aldım": the person's own row, no second confirmation.
  res := public.nohut_staff_claim_save(d2, 'personel', 1, 'f5000000-0000-4000-8000-000000000701', 'masraf', today, 2000, 'Buz');
  if public.nohut_staff_claim_decide(d2, 'personel', 1, 'f5000000-0000-4000-8000-000000000701', 'paid', 'Nakit')->>'status' <> 'ok' then
    raise exception 'received claim'; end if;
  res := public.nohut_enqueue_command(d2, 'personel', 1, 'f5000000-0000-4000-8000-000000000702', 'pay_received', jsonb_build_object(
    'weekStart', monday - 7, 'paidOn', today, 'method', 'Havale/EFT', 'kind', 'Ödeme', 'amountCents', 293667, 'expectedPaidCents', 0));
  if res->>'status' <> 'accepted' then raise exception 'pay_received: %', res; end if;
  caught := false;
  begin perform public.nohut_enqueue_command(d2, 'personel', 1, 'f5000000-0000-4000-8000-000000000703', 'pay_received', jsonb_build_object(
    'weekStart', monday - 7, 'paidOn', today, 'method', 'Kart', 'kind', 'Ödeme', 'amountCents', 1)); exception when others then caught := true; end;
  if not caught then raise exception 'an unknown method must be refused'; end if;
  res := public.nohut_staff_money_view(d2, 'personel', 1);
  if res->'received'->0->>'state' <> 'pending' or (res->'received'->0->>'amountCents')::bigint <> 293667 then raise exception 'waiting payment: %', res; end if;
  reset role;
  perform nohut_private.staff_reminders(clock_timestamp());
  select count(*) into n from nohut_private.cloud_notifications where restaurant_id = r1 and required_permission = 'payroll.manage' and (
    title = 'Syn Personel maaşını aldı · 2.936,67 ₺' and body like 'IBAN havale · %'
    or title = 'Syn Personel parasını aldı · 20 ₺' and body like 'Nakit · %Buz');
  if n <> 2 then raise exception 'received alerts: %', n; end if;
  set local role authenticated;
  if public.nohut_owner_orders_view(d2, 'personel', 1, today, today)->>'status' <> 'forbidden' then raise exception 'orders need sales.view'; end if;
  res := public.nohut_staff_claim_decide(d2, 'personel', 1, c2, 'cancelled');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', other, 'session_id', s3, 'aal', 'aal1')::text, true);
  if public.nohut_staff_claim_save(d3, 'personel', 1, gen_random_uuid(), 'avans', today, 100, 'x')->>'status' <> 'not_linked' then
    raise exception 'an unlinked account has no money'; end if;
  if public.nohut_staff_claim_decide(d3, 'personel', 1, c1, 'cancelled')->>'status' <> 'not_found' then raise exception 'not another person''s row'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'session_id', s1, 'aal', 'aal1')::text, true);
  res := public.nohut_staff_money_view(d1, 'yonetici', 1);
  if jsonb_array_length(res->'team') <> 2 or res->'team'->0->>'what' <> 'Domates ve maydanoz' then raise exception 'team money: %', res; end if;
  res := public.nohut_staff_claim_decide(d1, 'yonetici', 1, c1, 'paid', 'Havale/EFT');
  if public.nohut_staff_claim_decide(d1, 'yonetici', 1, c1, 'rejected')->>'status' <> 'already_decided' then raise exception 'decided once'; end if;
  reset role;
  if not exists (select 1 from nohut_private.cloud_notifications where notification_id = 'claim:' || c1 || ':paid'
      and recipient_employee_local_id = 2 and title = '450,50 ₺ ödendi · IBAN havale') then raise exception 'paid message'; end if;

  -- 5. Month orders: Brüt and Net
  insert into nohut_private.finance_month_snapshots(restaurant_id, month_key, view, calculated_at, source_revision)
    values (r1, to_char(today, 'YYYY-MM'), '{"platforms":[{"source":"Trendyol Go","grossCents":10000,"deductionCents":4000,"netCents":6000}]}', now(), 1);
  insert into nohut_private.orders(restaurant_id, order_id, local_order_id, channel, opened_at, business_day, status, total_kurus, entity_version, source_revision, updated_at, paid_kurus, due_kurus, cancelled)
  values (r1, gen_random_uuid(), 'a', 'masa', now(), today, 'closed', 5000, 1, 1, now(), 5000, 0, false),
         (r1, gen_random_uuid(), 'b', 'trendyol', now(), today, 'Delivered', 10000, 1, 1, now(), 0, 0, false),
         (r1, gen_random_uuid(), 'c', 'trendyol', now(), today, 'Cancelled', 700, 1, 1, now(), 0, 0, false),
         (r1, gen_random_uuid(), 'd', 'trendyol', now(), today, 'Created', 900, 1, 1, now(), 0, 0, false);
  -- Service times: Masa 10 min + Gel-Al 14 min handed over, a forgotten one and a typed-in one do not count.
  insert into nohut_private.pos_tables(restaurant_id, table_id, label, entity_version, source_revision, updated_at) values (r1, e1, 'Masa 2', 1, 1, now());
  update nohut_private.orders set table_id = e1, opened_at = now() - interval '50 minutes', delivered_at = now() - interval '40 minutes', closed_at = now()
    where restaurant_id = r1 and local_order_id = 'a';
  insert into nohut_private.orders(restaurant_id, order_id, local_order_id, channel, opened_at, delivered_at, closed_at, business_day, status, total_kurus, entity_version, source_revision, updated_at, paid_kurus, due_kurus, cancelled)
  values (r1, gen_random_uuid(), 'e', 'gel_al', now() - interval '14 minutes', now(), now(), today, 'closed', 0, 1, 1, now(), 0, 0, false),
         (r1, gen_random_uuid(), 'f', 'gel_al', now() - interval '20 hours', now(), now(), today, 'closed', 0, 1, 1, now(), 0, 0, false),
         (r1, gen_random_uuid(), 'g', 'gel_al', now(), now(), now(), today, 'closed', 0, 1, 1, now(), 0, 0, false);
  set local role authenticated;
  res := public.nohut_owner_orders_view(d1, 'yonetici', 1, date_trunc('month', today)::date, today);
  if jsonb_array_length(res->'orders') <> 6 or (select sum((x->>'cut')::numeric) from jsonb_array_elements(res->'orders') x where x->>'status' = 'Delivered') <> 0.4 then
    raise exception 'orders: %', res; end if;
  res := public.nohut_owner_overview_totals(d1, 'yonetici', today);
  if (res->'totals'->>'monthCents')::int <> 15000 or (res->'totals'->>'monthNetCents')::int <> 11000 or (res->'totals'->'cuts'->>'Trendyol Go')::numeric <> 0.4 then raise exception 'totals: %', res; end if;
  if (res->'totals'->'service'->'today'->>'deliveryMinutes')::numeric <> 12 or (res->'totals'->'service'->'today'->>'deliveryOrders')::int <> 2
    or (res->'totals'->'service'->'today'->>'stayMinutes')::numeric <> 50 or (res->'totals'->'service'->'month'->'tables'->0->>'table') <> 'Masa 2'
    or (res->'totals'->'service'->'month'->'tables'->0->>'orders')::int <> 1 then
    raise exception 'service: %', res->'totals'->'service'; end if;
  reset role;

  -- 6. Performansım: delivered platform orders while the person was at work.
  delete from nohut_private.shifts where restaurant_id = r1;
  insert into nohut_private.shifts(restaurant_id, shift_id, employee_id, employee_label, started_at, ended_at, source, source_revision, break_minutes, created_at, local_updated_at)
    values (r1, 'p1', e2, 'Syn Personel', now() - interval '1 hour', null, 'manual', 1, 0, now(), now()),
           (r1, 'p2', e1, 'Syn Boss', now() - interval '3 hours', now() - interval '2 hours', 'manual', 1, 0, now(), now());
  insert into nohut_private.performance_snapshots(restaurant_id, range_key, business_day, from_day, to_day, people, unassigned, totals, calculated_at, source_revision)
    values (r1, 'day', today, today, today, '[{"employeeId":1,"name":"Syn Boss","orders":0},{"employeeId":2,"name":"Syn Personel","orders":3}]', '{}', '{}', now(), 1);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
  res := public.nohut_personal_performance_view(d2, 'personel', 1, 'day');
  if (res->'performance'->'online'->>'cents')::int <> 10000 or res->'performance'->'online'->'channels'->0->>'source' <> 'Trendyol Go'
    or (res->'performance'->>'orders')::int <> 3 then raise exception 'online in own performance: %', res; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'session_id', s1, 'aal', 'aal1')::text, true);
  res := public.nohut_team_performance_view(d1, 'yonetici', 1, 'day');
  if (res->'team'->'people'->0->'online'->>'orders')::int <> 0 or (res->'team'->'people'->1->'online'->>'orders')::int <> 1 then
    raise exception 'online in team performance: %', res; end if;
  if has_function_privilege('authenticated', 'nohut_private.staff_reminders(timestamptz)', 'execute')
    or has_function_privilege('anon', 'public.nohut_staff_money_view(uuid,text,bigint)', 'execute') then raise exception 'exposed'; end if;
end $$;
rollback;
