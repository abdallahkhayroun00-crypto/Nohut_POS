-- Synthetic tests: reviews heard by the restaurant phone (Yemeksepeti, Migros).
begin;
do $$
declare
  r1 uuid := 'f6000000-0000-4000-8000-000000000001';
  ep1 uuid := 'f6000000-0000-4000-8000-000000000011';
  boss uuid := 'f6000000-0000-4000-8000-000000000101';
  staff uuid := 'f6000000-0000-4000-8000-000000000102';
  d1 uuid := 'f6000000-0000-4000-8000-000000000201';
  d2 uuid := 'f6000000-0000-4000-8000-000000000202';
  s1 uuid := 'f6000000-0000-4000-8000-000000000301';
  s2 uuid := 'f6000000-0000-4000-8000-000000000302';
  token text := repeat('9', 64);
  k1 text := repeat('a', 32);
  k2 text := repeat('b', 32);
  res jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner) values
    (boss, r1, 'syn_hboss', 1, 'Yönetici', true), (staff, r1, 'syn_hstaff', 2, 'Personel', false);
  perform nohut_private.enroll_device(boss, d1, s1, 'yonetici', 'Phone');
  perform nohut_private.enroll_device(staff, d2, s2, 'personel', 'Phone');
  insert into nohut_private.windows_agents(restaurant_id, authority_epoch, windows_device_id, token_sha256, expires_at)
    values (r1, ep1, 'f6000000-0000-4000-8000-000000000401', sha256(convert_to(token, 'UTF8')), now() + interval '1 day');
  delete from nohut_private.user_grants where user_id = staff and operation_id = 'reviews.view';

  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'session_id', s1, 'aal', 'aal1')::text, true);
  set local role authenticated;
  res := public.nohut_review_heard(d1, 'yonetici', 1, 'yemeksepeti', k1, ' Çok lezzetli ', 45, now());
  if res <> '{"status":"ok"}' then raise exception 'heard: %', res; end if;
  if not (public.nohut_review_heard(d1, 'yonetici', 1, 'yemeksepeti', k1, 'Çok lezzetli', 45, now()) ? 'known') then
    raise exception 'the same review twice'; end if;
  if public.nohut_review_heard(d1, 'yonetici', 1, 'other', k2, 'x', null, now())->>'status' <> 'invalid'
    or public.nohut_review_heard(d1, 'yonetici', 1, 'yemeksepeti', 'x', 'x', null, now())->>'status' <> 'invalid'
    or public.nohut_review_heard(d1, 'yonetici', 1, 'yemeksepeti', k2, ' ', null, now())->>'status' <> 'invalid'
    or public.nohut_review_heard(d1, 'yonetici', 1, 'yemeksepeti', k2, 'x', 51, now())->>'status' <> 'invalid'
    or public.nohut_review_heard(d1, 'yonetici', 1, 'yemeksepeti', k2, 'x', null, now() - interval '31 days')->>'status' <> 'invalid' then
    raise exception 'bad input accepted'; end if;
  -- Two days old: kept, not alerted.
  res := public.nohut_review_heard(d1, 'yonetici', 1, 'migros_yemek', k2, 'Eski', null, now() - interval '2 days');
  res := public.nohut_heard_reviews_view(d1, 'yonetici', 1);
  if jsonb_array_length(res->'reviews') <> 2 or res->'reviews'->0->>'comment' <> 'Çok lezzetli' then raise exception 'list: %', res; end if;
  reset role;

  if (select array_agg(notification_id || '|' || title || '|' || body) from nohut_private.cloud_notifications where restaurant_id = r1)
    <> array['review:yemeksepeti:phone:phone:' || k1 || '|Yeni Yorum · Yemeksepeti|4.5 ★ Çok lezzetli'] then raise exception 'one alert'; end if;
  if (select count(*) from nohut_private.app_push_outbox where restaurant_id = r1) <> 1 then raise exception 'one push'; end if;

  -- Without the right to see reviews: neither read nor write.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
  set local role authenticated;
  if public.nohut_heard_reviews_view(d2, 'personel', 1)->>'status' <> 'forbidden'
    or public.nohut_review_heard(d2, 'personel', 1, 'yemeksepeti', k2, 'x', null, now())->>'status' <> 'forbidden' then
    raise exception 'right ignored'; end if;
  reset role;
  insert into nohut_private.user_grants(user_id, operation_id, granted_by) values (staff, 'reviews.view', boss);
  set local role authenticated;
  -- The same words from a second phone in the same minutes.
  if not (public.nohut_review_heard(d2, 'personel', 1, 'yemeksepeti', k2, 'Çok lezzetli', 45, now())  ? 'known') then
    raise exception 'second phone doubled the review'; end if;
  reset role;

  set local role anon;
  res := public.nohut_agent_heard_reviews(token);
  if jsonb_array_length(res->'reviews') <> 2 then raise exception 'POS list: %', res; end if;
  reset role;
  if has_table_privilege('authenticated', 'nohut_private.heard_reviews', 'select')
    or has_function_privilege('anon', 'public.nohut_review_heard(uuid,text,bigint,text,text,text,integer,timestamptz)', 'execute') then
    raise exception 'too open'; end if;
end $$;
rollback;
