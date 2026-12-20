-- Owner 2026-12-20: a Yönetici / the owner on a new device needs the POS
-- "Onayla" and the code the POS shows. Synthetic data only.
\set ON_ERROR_STOP on
begin;
do $$
declare
  rid uuid := 'd7000000-0000-4000-8000-000000000001';
  owner_u uuid := 'd7000000-0000-4000-8000-000000000002';
  mgr uuid := 'd7000000-0000-4000-8000-000000000003';
  staff uuid := 'd7000000-0000-4000-8000-000000000004';
  dev uuid := 'd7000000-0000-4000-8000-0000000000d1';
  dev2 uuid := 'd7000000-0000-4000-8000-0000000000d2';
  old_pw text := repeat('o', 43);
  new_pw text := repeat('n', 43);
  mgr_pw text := repeat('m', 43);
  res jsonb;
  req uuid;
  code text;
  hash text;
begin
  -- Needs auth.users (owned by the platform); the plain migration-owner CI
  -- job cannot write it, the superuser job runs the whole flow.
  if not (select rolsuper from pg_roles where rolname = current_user) then return; end if;
  insert into nohut_private.restaurants(restaurant_id) values (rid);
  insert into auth.users(id, email, encrypted_password) values
    (owner_u, 'synthetic-owner@example.invalid', extensions.crypt(old_pw, extensions.gen_salt('bf', 4))),
    (mgr, 'mudur@users.nohut.invalid', extensions.crypt(mgr_pw, extensions.gen_salt('bf', 4))),
    (staff, 'deniz@users.nohut.invalid', extensions.crypt(repeat('s', 43), extensions.gen_salt('bf', 4)));
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner, active) values
    (owner_u, rid, 'sahip1', 1, 'Yönetici', true, true),
    (mgr, rid, 'mudur', 2, 'Yönetici', false, true),
    (staff, rid, 'deniz', 3, 'Personel', false, true);

  if public.nohut_device_request('deniz', dev, 'personel', 'Tel', repeat('s', 43))->>'status' <> 'not_required' then
    raise exception 'Personel must not need a POS approval';
  end if;
  if public.nohut_device_request('yok-boyle', dev, 'yonetici', 'Tel', new_pw)->>'status' <> 'unknown' then
    raise exception 'unknown user';
  end if;

  -- Owner on a new phone with a new PIN: pending, listed for the POS as pin_reset.
  if public.nohut_device_request('sahip1', dev, 'yonetici', 'Android', new_pw)->>'status' <> 'pending' then
    raise exception 'owner request not pending';
  end if;
  select (x->>'requestId')::uuid into req from jsonb_array_elements(nohut_private.link_pending(rid)) x
   where x->>'username' = 'sahip1' and x->>'kind' = 'pin_reset';
  if req is null then raise exception 'POS list misses the device request: %', nohut_private.link_pending(rid); end if;

  -- Only the phone that typed the PIN may read the request.
  if public.nohut_device_request_status('sahip1', dev, repeat('x', 43))->>'status' <> 'not_found' then
    raise exception 'other password read the request';
  end if;
  if public.nohut_device_request_status('sahip1', dev, new_pw)->>'status' <> 'pending' then raise exception 'status pending'; end if;

  -- A phone (not the POS) cannot approve.
  if nohut_private.link_decide(rid, req, true, null, null, 'phone:mudur', mgr)->>'status' <> 'pos_only' then
    raise exception 'phone approved a Yönetici device';
  end if;

  res := nohut_private.link_decide(rid, req, true, null, null, 'windows', null);
  if res->>'status' <> 'approved' or coalesce(res->>'code', '') !~ '^[0-9]{6}$' then raise exception 'POS approval: %', res; end if;
  code := res->>'code';
  if exists (select 1 from nohut_private.cloud_device_approvals where request_id = req and code_hash = code) then
    raise exception 'code stored in clear';
  end if;

  if public.nohut_device_request_status('sahip1', dev, new_pw)->>'status' <> 'code_required' then raise exception 'code_required'; end if;
  if public.nohut_device_request_status('sahip1', dev, new_pw, case when code = '000000' then '111111' else '000000' end)->>'status' <> 'wrong_code' then
    raise exception 'wrong code accepted';
  end if;
  -- Before the code: the new phone cannot be enrolled (aal1 PIN session).
  perform set_config('request.jwt.claims', jsonb_build_object('sub', owner_u, 'session_id', 'd7000000-0000-4000-8000-0000000000e1', 'aal', 'aal1')::text, true);
  begin
    perform public.nohut_register_device(dev, 'yonetici', 'Android');
    raise exception 'device enrolled before the code';
  exception when insufficient_privilege then
    if sqlerrm <> 'device_approval_required' then raise; end if;
  end;

  if public.nohut_device_request_status('sahip1', dev, new_pw, code)->>'status' <> 'confirmed' then raise exception 'right code refused'; end if;
  select encrypted_password into hash from auth.users where id = owner_u;
  if extensions.crypt(new_pw, hash) <> hash then raise exception 'new PIN did not become the sign-in PIN'; end if;
  if public.nohut_device_request_status('sahip1', dev, new_pw, code)->>'status' <> 'confirmed' then raise exception 'confirm not idempotent'; end if;

  perform public.nohut_register_device(dev, 'yonetici', 'Android');
  if public.nohut_device_request('sahip1', dev, 'yonetici', 'Android', new_pw)->>'status' <> 'trusted' then
    raise exception 'confirmed device is not trusted';
  end if;
  begin
    perform public.nohut_register_device(dev2, 'yonetici', 'Another');
    raise exception 'second device enrolled without approval';
  exception when insufficient_privilege then
    if sqlerrm <> 'device_approval_required' then raise; end if;
  end;

  -- Yönetici member with the right PIN on a new device: kind device; rejection works.
  if public.nohut_device_request('mudur', dev2, 'yonetici', 'Web', mgr_pw)->>'status' <> 'pending' then raise exception 'mgr pending'; end if;
  select request_id into req from nohut_private.cloud_device_approvals where username = 'mudur' and state = 'pending';
  if (select kind from nohut_private.cloud_device_approvals where request_id = req) <> 'device' then raise exception 'kind device'; end if;
  if nohut_private.link_decide(rid, req, false, null, null, 'windows', null)->>'status' <> 'rejected' then raise exception 'reject'; end if;
  if public.nohut_device_request_status('mudur', dev2, mgr_pw)->>'status' <> 'rejected' then raise exception 'rejected status'; end if;
  if public.nohut_device_request('mudur', dev2, 'yonetici', 'Web', mgr_pw)->>'status' <> 'rejected' then raise exception 'retry within 2 minutes'; end if;
  select encrypted_password into hash from auth.users where id = mgr;
  if extensions.crypt(mgr_pw, hash) <> hash then raise exception 'member PIN changed without approval'; end if;
end $$;
rollback;
select 'PASS: Yönetici new device needs POS approval + code; PIN reset only after both' as result;
