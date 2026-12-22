-- Synthetic tests for owner projections (Market Fiyat + Google in the cloud):
--   * Windows agent reports market_prices / google_profile; secrets refused
--   * Yönetici reads them (empty before any report), canReply follows reviews.reply
--   * Personel without google.view is forbidden; other restaurant sees nothing
--   * google_review_reply is accepted by the command queue only when confirmed
begin;

do $$
declare
  r1 uuid := 'f1000000-0000-4000-8000-000000000001';
  r2 uuid := 'f2000000-0000-4000-8000-000000000002';
  ep1 uuid := 'f1000000-0000-4000-8000-000000000011';
  ep2 uuid := 'f2000000-0000-4000-8000-000000000012';
  u_owner uuid := 'f1000000-0000-4000-8000-000000000101';
  u_staff uuid := 'f1000000-0000-4000-8000-000000000102';
  u_other uuid := 'f2000000-0000-4000-8000-000000000103';
  d_owner uuid := 'f1000000-0000-4000-8000-000000000201';
  d_staff uuid := 'f1000000-0000-4000-8000-000000000202';
  d_other uuid := 'f2000000-0000-4000-8000-000000000203';
  s_owner uuid := 'f1000000-0000-4000-8000-000000000301';
  s_staff uuid := 'f1000000-0000-4000-8000-000000000302';
  s_other uuid := 'f2000000-0000-4000-8000-000000000303';
  w_dev uuid := 'f1000000-0000-4000-8000-000000000401';
  agent_token text := repeat('f', 64);
  res jsonb;
  caught boolean;
  bad jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1), (r2);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1), (r2, ep2);
  insert into nohut_private.sync_migrations(restaurant_id, migration_id, authority_epoch, snapshot_revision, snapshot_seq, schema_version, manifest_sha256, status)
    values (r1, gen_random_uuid(), ep1, 1, 1, 1, repeat('a', 64), 'active'),
           (r2, gen_random_uuid(), ep2, 1, 1, 1, repeat('b', 64), 'active');
  insert into nohut_private.sync_checkpoints(restaurant_id, authority_epoch) values (r1, ep1), (r2, ep2);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner)
    values (u_owner, r1, 'syn_proj_owner', 1, 'Yönetici', true),
           (u_staff, r1, 'syn_proj_staff', 2, 'Personel', false),
           (u_other, r2, 'syn_proj_other', 1, 'Yönetici', true);
  insert into nohut_private.user_grants(user_id, operation_id)
    select u_staff, x from unnest(array['menu.view', 'payments.take', 'orders.create', 'receipts.print']) x;
  perform nohut_private.enroll_device(u_owner, d_owner, s_owner, 'yonetici', 'Owner Phone');
  perform nohut_private.enroll_device(u_staff, d_staff, s_staff, 'personel', 'Staff Phone');
  perform nohut_private.enroll_device(u_other, d_other, s_other, 'yonetici', 'Other Phone');
  insert into nohut_private.windows_agents(restaurant_id, authority_epoch, windows_device_id, token_sha256, expires_at)
    values (r1, ep1, w_dev, sha256(convert_to(agent_token, 'UTF8')), now() + interval '1 day');

  -- 1. Before any report the owner sees "empty"
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_owner, 'session_id', s_owner, 'aal', 'aal2')::text, true);
  set local role authenticated;
  res := public.nohut_owner_projection_view(d_owner, 'yonetici', 1, 'market_prices');
  if res->>'status' <> 'empty' then raise exception 'expected empty, got %', res; end if;
  res := public.nohut_owner_projection_view(d_owner, 'yonetici', 1, 'bogus');
  if res->>'status' <> 'invalid_kind' then raise exception 'expected invalid_kind, got %', res; end if;

  -- 2. Agent reports both projections; a secret-looking key is refused
  reset role;
  set local role anon;
  perform public.nohut_agent_report_owner_projection(agent_token, 'market_prices',
    '{"sourceRevision":7,"items":[{"key":"nohut","title":"Nohut 1 kg","market":"Synthetic Market","priceCents":8950,"previousPriceCents":7990}]}'::jsonb);
  perform public.nohut_agent_report_owner_projection(agent_token, 'google_profile',
    '{"profile":{"title":"Synthetic Falafel"},"averageRating":4.7,"totalReviewCount":12,"reviews":[{"reviewId":"rev-1","starRating":"FIVE","comment":"Harika"}]}'::jsonb);
  caught := false;
  begin
    perform public.nohut_agent_report_owner_projection(agent_token, 'google_profile', '{"profile":{"token":"x"}}'::jsonb);
  exception when insufficient_privilege then caught := true;
  end;
  if not caught then raise exception 'secret key in projection must be refused'; end if;
  caught := false;
  begin
    perform public.nohut_agent_report_owner_projection(agent_token, 'orders', '{}'::jsonb);
  exception when invalid_parameter_value then caught := true;
  end;
  if not caught then raise exception 'unknown projection kind must be refused'; end if;

  -- 3. Owner reads them; owner can reply
  reset role;
  set local role authenticated;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_owner, 'session_id', s_owner, 'aal', 'aal2')::text, true);
  res := public.nohut_owner_projection_view(d_owner, 'yonetici', 1, 'market_prices');
  if res->>'status' <> 'ok' or (res->'payload'->'items'->0->>'priceCents')::int <> 8950 then
    raise exception 'owner market read failed: %', res;
  end if;
  res := public.nohut_owner_projection_view(d_owner, 'yonetici', 1, 'google_profile');
  if res->>'status' <> 'ok' or (res->>'canReply')::boolean is not true
    or res->'payload'->'reviews'->0->>'reviewId' <> 'rev-1' then
    raise exception 'owner google read failed: %', res;
  end if;

  -- 4. Personel without google.view is forbidden
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_staff, 'session_id', s_staff, 'aal', 'aal1')::text, true);
  res := public.nohut_owner_projection_view(d_staff, 'personel', 1, 'google_profile');
  if res->>'status' <> 'forbidden' then raise exception 'staff must be forbidden, got %', res; end if;

  -- 5. Other restaurant sees nothing of r1
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_other, 'session_id', s_other, 'aal', 'aal2')::text, true);
  res := public.nohut_owner_projection_view(d_other, 'yonetici', 1, 'market_prices');
  if res->>'status' <> 'empty' then raise exception 'cross-restaurant leak: %', res; end if;

  -- 5b. Trendyol GO reviews (Geri Bildirimler) projection
  reset role;
  set local role anon;
  perform public.nohut_agent_report_owner_projection(agent_token, 'platform_reviews',
    '{"total":1,"average10":9,"reviews":[{"platform":"trendyol_go","reviewId":"t-1","average":9,"comment":"Lezzetli"}]}'::jsonb);
  reset role;
  set local role authenticated;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_owner, 'session_id', s_owner, 'aal', 'aal2')::text, true);
  res := public.nohut_owner_projection_view(d_owner, 'yonetici', 1, 'platform_reviews');
  if res->>'status' <> 'ok' or res->'payload'->'reviews'->0->>'reviewId' <> 't-1' then
    raise exception 'owner platform reviews read failed: %', res;
  end if;

  -- 5c. Ordering extras (campaigns) and Açık Hesaplar reach the staff phone
  reset role;
  set local role anon;
  perform public.nohut_agent_report_owner_projection(agent_token, 'ordering_menu',
    '{"products":[{"id":-100123,"name":"Synthetic Menü","category":"campaign","price":250,"active":true}]}'::jsonb);
  perform public.nohut_agent_report_owner_projection(agent_token, 'open_accounts',
    '{"accounts":[{"name":"Sentetik Kişi","dueCents":25000,"orders":[{"id":7,"dueCents":25000}]}]}'::jsonb);
  reset role;
  set local role authenticated;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_staff, 'session_id', s_staff, 'aal', 'aal1')::text, true);
  res := public.nohut_owner_projection_view(d_staff, 'personel', 1, 'ordering_menu');
  if res->>'status' <> 'ok' or res->'payload'->'products'->0->>'category' <> 'campaign' then
    raise exception 'staff ordering menu read failed: %', res;
  end if;
  res := public.nohut_owner_projection_view(d_staff, 'personel', 1, 'open_accounts');
  if res->>'status' <> 'ok' or res->'payload'->'accounts'->0->>'name' <> 'Sentetik Kişi' then
    raise exception 'staff open accounts read failed: %', res;
  end if;
  -- A campaign line, a name and an existing account are accepted; a phone number is not
  res := public.nohut_enqueue_command(d_staff, 'personel', 1, gen_random_uuid(), 'create_order',
    '{"expectedRevision":0,"source":"Gel-Al","table":null,"pickupChannel":"Tezgahtan","serviceMode":"Paket","customer":{"name":"Sentetik Kişi","accountOrderId":7},"lines":[{"productId":-100123,"qty":1,"expectedPriceCents":25000,"note":"","removed":[]}]}'::jsonb);
  if res->>'status' <> 'accepted' then raise exception 'campaign order refused: %', res; end if;
  foreach bad in array array[
    '{"expectedRevision":0,"source":"Gel-Al","customer":{"phone":"0000"},"lines":[{"productId":1,"qty":1}]}',
    '{"expectedRevision":0,"source":"Gel-Al","lines":[{"productId":-5,"qty":1}]}']::jsonb[] loop
    caught := false;
    begin
      perform public.nohut_enqueue_command(d_staff, 'personel', 1, gen_random_uuid(), 'create_order', bad);
    exception when invalid_parameter_value then caught := true;
    end;
    if not caught then raise exception 'must be refused: %', bad; end if;
  end loop;
  res := public.nohut_enqueue_command(d_staff, 'personel', 1, gen_random_uuid(), 'print_account',
    '{"orderId":7,"expectedDueCents":25000}'::jsonb);
  if res->>'status' <> 'accepted' then raise exception 'print_account refused: %', res; end if;

  -- 6. google_review_reply through the command queue
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_owner, 'session_id', s_owner, 'aal', 'aal2')::text, true);
  caught := false;
  begin
    perform public.nohut_enqueue_command(d_owner, 'yonetici', 1, gen_random_uuid(), 'google_review_reply',
      '{"reviewId":"rev-1","comment":"Teşekkürler","confirmed":false}'::jsonb);
  exception when invalid_parameter_value then caught := true;
  end;
  if not caught then raise exception 'unconfirmed reply must be refused'; end if;
  res := public.nohut_enqueue_command(d_owner, 'yonetici', 1, gen_random_uuid(), 'google_review_reply',
    '{"reviewId":"rev-1","comment":"Teşekkürler","confirmed":true}'::jsonb);
  raise notice 'enqueue result %', res;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_staff, 'session_id', s_staff, 'aal', 'aal1')::text, true);
  caught := false;
  begin
    perform public.nohut_enqueue_command(d_staff, 'personel', 1, gen_random_uuid(), 'google_review_reply',
      '{"reviewId":"rev-1","comment":"x","confirmed":true}'::jsonb);
  exception when insufficient_privilege then caught := true;
  end;
  if not caught then raise exception 'staff without reviews.reply must be refused'; end if;
end $$;

rollback;
