-- Owner 2026-12-22: a signed-in Yönetici phone accepts another phone of an
-- existing Yönetici account with the 6-digit code; new accounts and a new PIN
-- stay on the Nohut POS. Synthetic data only.
\set ON_ERROR_STOP on
begin;
do $$
declare
  rid uuid := 'd8000000-0000-4000-8000-000000000001';
  rid2 uuid := 'd8000000-0000-4000-8000-000000000009';
  u uuid[] := array['d8000000-0000-4000-8000-000000000002', 'd8000000-0000-4000-8000-000000000003',
                    'd8000000-0000-4000-8000-000000000004', 'd8000000-0000-4000-8000-000000000005',
                    'd8000000-0000-4000-8000-000000000006'];
  names text[] := array['patron8', 'mudur8', 'deniz8', 'ayse8', 'baska8'];
  roles text[] := array['Yönetici', 'Müdür', 'Personel', 'Yönetici', 'Yönetici'];
  dev uuid := 'd8000000-0000-4000-8000-0000000000d1';
  dev2 uuid := 'd8000000-0000-4000-8000-0000000000d2';
  pw text := repeat('a', 43);
  res jsonb;
  req uuid;
  code text;
  i int;
begin
  if not (select rolsuper from pg_roles where rolname = current_user) then return; end if;
  insert into nohut_private.restaurants(restaurant_id) values (rid), (rid2);
  for i in 1..5 loop
    insert into auth.users(id, email, encrypted_password) values
      (u[i], names[i] || '@users.nohut.invalid', extensions.crypt(pw, extensions.gen_salt('bf', 4)));
    insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner, active)
      values (u[i], case when i = 5 then rid2 else rid end, names[i], i, roles[i], false, true);
    insert into nohut_private.devices(device_id, user_id, client, label)
      values (('d8000000-0000-4000-8000-00000000010' || i)::uuid, u[i], 'yonetici', 'Eski telefon');
    insert into nohut_private.sessions(session_id, user_id, device_id)
      values (('d8000000-0000-4000-8000-00000000020' || i)::uuid, u[i], ('d8000000-0000-4000-8000-00000000010' || i)::uuid);
  end loop;
  -- The Müdür has the permission too: only the role decides here.
  foreach i in array array[1, 2, 5] loop
    insert into nohut_private.user_grants(user_id, operation_id, granted_by) values (u[i], 'staff.manage', u[1]);
  end loop;

  -- ayse8 (Yönetici, right PIN) on a new phone.
  if public.nohut_device_request('ayse8', dev, 'yonetici', 'PWA · Chrome · Android · Yer: Paris, Fransa', pw)->>'status' <> 'pending' then
    raise exception 'not pending'; end if;
  select request_id into req from nohut_private.cloud_device_approvals where user_id = u[4] and state = 'pending';

  -- Müdür, Personel and another restaurant get nothing, and nothing changes.
  foreach i in array array[2, 3, 5] loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u[i], 'session_id', 'd8000000-0000-4000-8000-00000000020' || i, 'aal', 'aal1')::text, true);
    res := public.nohut_decide_link(('d8000000-0000-4000-8000-00000000010' || i)::uuid, 'yonetici', req, true, null);
    if res ? 'code' or res->>'status' not in ('forbidden', 'not_found', 'client_not_allowed') then
      raise exception '% decided: %', names[i], res; end if;
  end loop;
  if (select state from nohut_private.cloud_device_approvals where request_id = req) <> 'pending' then raise exception 'state moved'; end if;

  -- The other Yönetici sees where it comes from, accepts and gets the code.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u[1], 'session_id', 'd8000000-0000-4000-8000-000000000201', 'aal', 'aal1')::text, true);
  res := public.nohut_link_requests('d8000000-0000-4000-8000-000000000101', 'yonetici');
  if not exists (select 1 from jsonb_array_elements(res->'requests') x where x->>'requestId' = req::text
      and x->>'kind' = 'device' and x->>'label' = 'PWA · Chrome · Android · Yer: Paris, Fransa') then raise exception 'list: %', res; end if;
  res := public.nohut_decide_link('d8000000-0000-4000-8000-000000000101', 'yonetici', req, true, null);
  if res->>'status' <> 'approved' or coalesce(res->>'code', '') !~ '^[0-9]{6}$' then raise exception 'approve: %', res; end if;
  code := res->>'code';
  if (select decided_by from nohut_private.cloud_device_approvals where request_id = req) <> 'phone:patron8' then raise exception 'actor'; end if;
  -- A second tap never shows a code again.
  if public.nohut_decide_link('d8000000-0000-4000-8000-000000000101', 'yonetici', req, true, null) ? 'code' then raise exception 'code twice'; end if;
  if public.nohut_device_request_status('ayse8', dev, pw)->>'status' <> 'code_required' then raise exception 'code_required'; end if;
  if public.nohut_device_request_status('ayse8', dev, pw, code)->>'status' <> 'confirmed' then raise exception 'code refused'; end if;

  -- A new PIN stays on the POS, also when the request changed while waiting.
  if public.nohut_device_request('ayse8', dev2, 'yonetici', 'APK', pw)->>'status' <> 'pending' then raise exception 'second pending'; end if;
  select request_id into req from nohut_private.cloud_device_approvals where user_id = u[4] and device_id = dev2 and state = 'pending';
  perform public.nohut_device_request('ayse8', dev2, 'yonetici', 'APK', repeat('z', 43));
  res := public.nohut_decide_link('d8000000-0000-4000-8000-000000000101', 'yonetici', req, true, null);
  if res <> '{"status":"pos_only"}'::jsonb then raise exception 'pin_reset from a phone: %', res; end if;
  if public.nohut_decide_link('d8000000-0000-4000-8000-000000000101', 'yonetici', req, false, null)->>'status' <> 'rejected' then raise exception 'phone may reject'; end if;

  -- A new Yönetici account stays on the POS.
  insert into nohut_private.cloud_link_requests(restaurant_id, user_id, username, client, device_label)
    values (rid, u[5], 'yeni8', 'yonetici', 'APK') returning request_id into req;
  if public.nohut_decide_link('d8000000-0000-4000-8000-000000000101', 'yonetici', req, true, 'Yönetici')->>'status' <> 'pos_only' then
    raise exception 'new Yönetici account from a phone'; end if;
end $$;
rollback;
select 'PASS: a Yönetici phone accepts another Yönetici phone with the code; PIN reset and new accounts stay on the POS' as result;
