-- Synthetic E2E test for 6-char mixed alphanumeric cloud activation invites
-- (Personel & Yönetici, stable pos_employee_id linkage, single-use, expiry,
-- 5-attempt lockout, throttling, role isolation, no separate Finans activation).
begin;

do $$
declare
  r1 uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
  r2 uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb2';
  owner1 uuid := '11111111-1111-4111-8111-111111111111';
  staff1 uuid := '22222222-2222-4222-8222-222222222222';
  mgr1 uuid := '33333333-3333-4333-8333-333333333333';
  dup_user uuid := '44444444-4444-4444-8444-444444444444';
  fresh_user uuid := '66666666-6666-4666-8666-666666666666';
  dev_staff uuid := 'd1111111-1111-4111-8111-111111111111';
  sess_staff uuid := '51111111-1111-4111-8111-111111111111';
  dev_mgr uuid := 'd2222222-2222-4222-8222-222222222222';
  sess_mgr uuid := '52222222-2222-4222-8222-222222222222';
  inv jsonb;
  inv_mgr jsonb;
  res jsonb;
  code_staff text;
  code_mgr text;
  stored_verifier text;
  audit_hits integer;
  auth_res text;
  err_caught boolean;
  i integer;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1), (r2);

  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner, active)
  values (owner1, r1, 'owner_one', 1, 'Yönetici', true, true);

  -- 1. Non-MFA (aal1) owner must be refused from issuing invites.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', owner1, 'aal', 'aal1')::text, true);
  err_caught := false;
  begin
    perform public.nohut_issue_cloud_activation_invite('ahmet_staff', 10, 'Personel');
  exception when insufficient_privilege then
    err_caught := true;
  end;
  if not err_caught then raise exception 'expected mfa_required refusal on aal1'; end if;

  -- 2. Owner with aal2 issues a 6-char mixed alphanumeric Personel invite bound to pos_employee_id=10.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', owner1, 'aal', 'aal2')::text, true);
  inv := public.nohut_issue_cloud_activation_invite('ahmet_staff', 10, 'Personel');
  code_staff := inv->>'code';
  if length(code_staff) <> 6 or code_staff !~ '^[A-Z0-9]{6}$' or code_staff !~ '[A-Z]' or code_staff !~ '[0-9]' then
    raise exception 'expected exact 6-char mixed alphanumeric code without hyphen/space, got %', code_staff;
  end if;

  -- Verify plaintext code is NEVER stored in table or security_audit.
  select code_verifier into stored_verifier
    from nohut_private.cloud_activation_invites where invite_id = (inv->>'invite_id')::uuid;
  if stored_verifier = code_staff or stored_verifier like '%' || code_staff || '%' then
    raise exception 'plaintext activation code leaked in code_verifier';
  end if;
  select count(*) into audit_hits
    from nohut_private.security_audit
   where restaurant_id = r1 and detail::text like '%' || code_staff || '%';
  if audit_hits <> 0 then raise exception 'plaintext activation code leaked in security_audit'; end if;

  -- 3. Cross-tenant activation must fail with generic invalid_activation.
  res := nohut_private.consume_cloud_activation_invite(
    r2, 'ahmet_staff', code_staff, staff1, dev_staff, sess_staff, 'personel', '58291', 'Test Phone'
  );
  if res->>'status' <> 'invalid_activation' then raise exception 'cross-tenant activation must fail, got %', res; end if;

  -- 4. Case-insensitive activation on Personel succeeds, links pos_employee_id=10, and sets 5-digit PIN.
  res := nohut_private.consume_cloud_activation_invite(
    r1, 'ahmet_staff', lower(code_staff), staff1, dev_staff, sess_staff, 'personel', '58291', 'Personel Android'
  );
  if res->>'status' <> 'activated' or (res->>'pos_employee_id')::integer <> 10 then
    raise exception 'unexpected personel activation result: %', res;
  end if;

  -- 5. Single-use replay must fail.
  res := nohut_private.consume_cloud_activation_invite(
    r1, 'ahmet_staff', code_staff, dup_user, dev_staff, sess_staff, 'personel', '58291', 'Replay'
  );
  if res->>'status' <> 'invalid_activation' then raise exception 'replay of consumed invite must fail, got %', res; end if;

  -- 6. Role isolation: Personel has tables.view on personel, DENIED finance.view on yonetici.
  auth_res := nohut_private.authorize(staff1, sess_staff, dev_staff, 'personel', 'tables.view', 1);
  if auth_res <> 'ok' then raise exception 'personel should have tables.view, got %', auth_res; end if;
  auth_res := nohut_private.authorize(staff1, sess_staff, dev_staff, 'yonetici', 'finance.view', 1);
  if auth_res = 'ok' then raise exception 'personel must NOT have finance.view'; end if;

  -- 7. Duplicate binding of pos_employee_id=10 to another username must be refused.
  err_caught := false;
  begin
    perform public.nohut_issue_cloud_activation_invite('other_user', 10, 'Personel');
  exception when unique_violation then
    err_caught := true;
  end;
  if not err_caught then raise exception 'duplicate pos_employee_id binding must be refused'; end if;

  -- 8. Manager (Yönetici) 6-char activation works on yonetici client and grants finance.view
  --    directly via role grants (no separate Finans activation code required).
  inv_mgr := public.nohut_issue_cloud_activation_invite('ayse_yonetici', 20, 'Yönetici');
  code_mgr := inv_mgr->>'code';
  if length(code_mgr) <> 6 or code_mgr !~ '[A-Z]' or code_mgr !~ '[0-9]' then
    raise exception 'expected 6-char mixed code for manager, got %', code_mgr;
  end if;
  res := nohut_private.consume_cloud_activation_invite(
    r1, 'ayse_yonetici', code_mgr, mgr1, dev_mgr, sess_mgr, 'yonetici', '49173', 'Yönetici PWA'
  );
  if res->>'status' <> 'activated' or (res->>'pos_employee_id')::integer <> 20 then
    raise exception 'unexpected manager activation result: %', res;
  end if;
  auth_res := nohut_private.authorize(mgr1, sess_mgr, dev_mgr, 'yonetici', 'finance.view', 1);
  if auth_res <> 'ok' then raise exception 'authorized manager must access finance.view without separate code, got %', auth_res; end if;

  -- 9. Failures are PERSISTED (returned, not raised): 5 wrong codes lock the invite; the
  --    correct code is then refused even for a valid unlinked user; 10 failures in the
  --    window trip the throttle. (A raised failure would roll back its own counters.)
  inv := public.nohut_issue_cloud_activation_invite('mehmet_lock', 30, 'Personel');
  for i in 1..5 loop
    res := nohut_private.consume_cloud_activation_invite(
      r1, 'mehmet_lock', 'WRONG9', fresh_user, dev_staff, sess_staff, 'personel', '58291', 'Brute');
    if res->>'status' <> 'invalid_activation' then raise exception 'wrong code must be refused, got %', res; end if;
  end loop;
  if (select failed_attempts from nohut_private.cloud_activation_invites where invite_id = (inv->>'invite_id')::uuid) <> 5 then
    raise exception 'failed attempts were not persisted';
  end if;
  if (select count(*) from nohut_private.cloud_activation_attempts where restaurant_id = r1 and username = 'mehmet_lock' and not succeeded) <> 5 then
    raise exception 'attempt rows were not persisted';
  end if;
  res := nohut_private.consume_cloud_activation_invite(
    r1, 'mehmet_lock', inv->>'code', fresh_user, dev_staff, sess_staff, 'personel', '58291', 'AfterLock');
  if res->>'status' <> 'invalid_activation' then raise exception 'locked invite must refuse even the correct code, got %', res; end if;
  if (select (e->>'status') from jsonb_array_elements(public.nohut_list_cloud_activation_invites()) e
       where e->>'username' = 'mehmet_lock') <> 'expired' then
    raise exception 'locked invite must be listed as expired/locked';
  end if;
  for i in 1..4 loop
    perform nohut_private.consume_cloud_activation_invite(
      r1, 'mehmet_lock', 'WRONG9', fresh_user, dev_staff, sess_staff, 'personel', '58291', 'Brute');
  end loop;
  res := nohut_private.consume_cloud_activation_invite(
    r1, 'mehmet_lock', inv->>'code', fresh_user, dev_staff, sess_staff, 'personel', '58291', 'Throttled');
  if res->>'status' <> 'too_many_attempts' then raise exception '10 failures must throttle, got %', res; end if;

  -- 10. Listing invites never returns code_verifier or plaintext code.
  res := public.nohut_list_cloud_activation_invites();
  if res::text like '%code_verifier%' or res::text like '%' || code_mgr || '%' then
    raise exception 'invite list leaked verifier or plaintext code';
  end if;

  -- 11. Public wrapper: identity from the JWT only; username resolves the restaurant.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', owner1, 'aal', 'aal2')::text, true);
  inv := public.nohut_issue_cloud_activation_invite('wrapper_user', 40, 'Personel');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fresh_user, 'aal', 'aal1',
      'session_id', '77777777-7777-4777-8777-777777777777')::text, true);
  res := public.nohut_activate_account('wrapper_user', 'ZZZZZ9', 'd3333333-3333-4333-8333-333333333333', 'personel', '58291', 'Tel');
  if res->>'status' <> 'invalid_activation' then raise exception 'wrong code via wrapper, got %', res; end if;
  res := public.nohut_activate_account('wrapper_user', inv->>'code', 'd3333333-3333-4333-8333-333333333333', 'personel', '58291', 'Tel');
  if res->>'status' <> 'activated' or (res->>'pos_employee_id')::integer <> 40 then raise exception 'wrapper activation: %', res; end if;
end $$;

rollback;
