-- Owner 2026-12-22: Bilgilerim, and PIN / username changed from the phone. Synthetic data only.
\set ON_ERROR_STOP on
begin;
do $$
declare
  r1 uuid := 'f6000000-0000-4000-8000-000000000001';
  boss uuid := 'f6000000-0000-4000-8000-000000000101';
  staff uuid := 'f6000000-0000-4000-8000-000000000102';
  d1 uuid := 'f6000000-0000-4000-8000-000000000201';
  d2 uuid := 'f6000000-0000-4000-8000-000000000202';
  d3 uuid := 'f6000000-0000-4000-8000-000000000203';
  s1 uuid := 'f6000000-0000-4000-8000-000000000301';
  s2 uuid := 'f6000000-0000-4000-8000-000000000302';
  s3 uuid := 'f6000000-0000-4000-8000-000000000303';
  full_profile jsonb := '{"birthDate":"1999-04-23","phone":"+90 (555) 000-00-00","email":"syn.personel@example.com","iban":"TR33 0006 1005 1978 6457 8413 26","ibanName":"Syn Personel","emergencyName":"Syn Yakın","emergencyPhone":"05550000001","photoUrl":"https://media.example.com/a/b.jpg?e=1&t=x"}';
  me text;
  old_me text;
  res jsonb;
  caught boolean;
  mail text;
begin
  if not nohut_private.iban_ok('TR330006100519786457841326') or nohut_private.iban_ok('TR330006100519786457841327')
    or nohut_private.iban_ok('TR3300061005197864578413') or not nohut_private.iban_ok('GB82WEST12345698765432') then raise exception 'iban'; end if;
  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner) values
    (boss, r1, 'syn_pboss', 1, 'Yönetici', true), (staff, r1, 'syn_pstaff', 2, 'Personel', false);
  perform nohut_private.enroll_device(boss, d1, s1, 'yonetici', 'Phone');
  perform nohut_private.enroll_device(staff, d2, s2, 'personel', 'Phone');
  insert into nohut_private.user_grants(user_id, operation_id, granted_by) values (staff, 'shifts.self', boss);

  me := jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text;
  perform set_config('request.jwt.claims', me, true);
  set local role authenticated;
  res := public.nohut_staff_profile_save(d2, 'personel', 1, full_profile);
  if res->>'status' <> 'ok' or res->'mine'->>'iban' <> 'TR330006100519786457841326' or res->'mine'->>'phone' <> '+905550000000'
    or res->'mine'->>'birthDate' <> '1999-04-23' then raise exception 'save: %', res; end if;
  if public.nohut_staff_profile_save(d2, 'personel', 1, full_profile || '{"iban":"TR330006100519786457841327"}')->>'status' <> 'invalid_iban'
    or public.nohut_staff_profile_save(d2, 'personel', 1, full_profile || '{"email":"syn.example.com"}')->>'status' <> 'invalid'
    or public.nohut_staff_profile_save(d2, 'personel', 1, full_profile || '{"photoUrl":"http://media.example.com/a.jpg"}')->>'status' <> 'invalid'
    or public.nohut_staff_profile_save(d2, 'personel', 1, full_profile || '{"photoUrl":"https://192.168.1.1/a.jpg"}')->>'status' <> 'invalid'
    or public.nohut_staff_profile_save(d2, 'personel', 1, full_profile || '{"birthDate":"1999-02-31"}')->>'status' <> 'invalid'
    or public.nohut_staff_profile_save(d2, 'personel', 1, full_profile || '{"phone":"abc"}')->>'status' <> 'invalid' then
    raise exception 'bad values must be refused'; end if;
  -- Every field is optional, the IBAN too.
  if public.nohut_staff_profile_save(d2, 'personel', 1, '{"photoUrl":"https://media.example.com/a.jpg"}')->>'status' <> 'ok'
    or public.nohut_staff_profile_save(d2, 'personel', 1, '{}')->>'status' <> 'ok'
    or public.nohut_staff_profile_save(d2, 'personel', 1, full_profile)->>'status' <> 'ok' then
    raise exception 'an empty IBAN must be accepted'; end if;
  res := public.nohut_staff_profile_view(d2, 'personel', 1);
  if (res->>'manage')::boolean or res->'team' <> 'null'::jsonb or res->'mine'->>'ibanName' <> 'Syn Personel' then raise exception 'own view: %', res; end if;
  reset role;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'session_id', s1, 'aal', 'aal1')::text, true);
  set local role authenticated;
  res := public.nohut_staff_profile_view(d1, 'yonetici', 1);
  if jsonb_array_length(res->'team') <> 2 or not (res->'team') @> '[{"employeeId":2,"iban":"TR330006100519786457841326"}]' then raise exception 'team: %', res; end if;
  reset role;

  -- Login change: only with a fresh password sign-in.
  perform set_config('request.jwt.claims', me, true);
  set local role authenticated;
  caught := false;
  begin perform public.nohut_change_login(d2, 'syn_new', repeat('n', 43), '11223');
  exception when insufficient_privilege then caught := true; end;
  if not caught then raise exception 'an old sign-in must not change the login'; end if;
  reset role;

  -- The rest writes auth.users, which only the superuser CI job may do.
  if not (select rolsuper from pg_roles where rolname = current_user) then return; end if;
  insert into auth.users(id, email, encrypted_password) values
    (boss, 'synthetic-owner2@example.invalid', extensions.crypt(repeat('b', 43), extensions.gen_salt('bf', 4))),
    (staff, 'syn_pstaff@users.nohut.invalid', extensions.crypt(repeat('s', 43), extensions.gen_salt('bf', 4)));
  insert into auth.identities(provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
    values (staff::text, staff, jsonb_build_object('sub', staff, 'email', 'syn_pstaff@users.nohut.invalid'), 'email', now(), now(), now());
  perform nohut_private.enroll_device(staff, d3, s3, 'personel', 'Second phone');
  perform nohut_private.set_pin(staff, d3, s3, '99999');
  me := jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1',
    'amr', jsonb_build_array(jsonb_build_object('method', 'password', 'timestamp', extract(epoch from now())::bigint)))::text;
  perform set_config('request.jwt.claims', me, true);
  if public.nohut_change_login(d2, 'syn_pboss', repeat('n', 43), '11223')->>'status' <> 'taken' then raise exception 'taken'; end if;
  if public.nohut_change_login(d2, 'A b', repeat('n', 43), '11223')->>'status' <> 'invalid' then raise exception 'invalid name'; end if;
  res := public.nohut_change_login(d2, 'Syn_New', repeat('n', 43), '11223');
  if res <> '{"status":"ok","username":"syn_new"}' then raise exception 'change: %', res; end if;
  select email into mail from auth.users where id = staff;
  if mail <> 'syn_new@users.nohut.invalid' or (select username from nohut_private.app_users where user_id = staff) <> 'syn_new'
    or (select identity_data->>'email' from auth.identities where user_id = staff) <> mail
    or not exists (select 1 from auth.users where id = staff and extensions.crypt(repeat('n', 43), encrypted_password) = encrypted_password)
    or (select count(*) from nohut_private.devices where user_id = staff and extensions.crypt('11223', pin_verifier) = pin_verifier) <> 2 then
    raise exception 'every phone and the sign-in must follow: %', mail; end if;
  if exists (select 1 from nohut_private.security_audit where action = 'account.login_changed' and detail::text ~ '11223|nnnn') then raise exception 'no secret in the audit'; end if;
  -- The owner keeps the real e-mail.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'session_id', s1, 'aal', 'aal1',
    'amr', jsonb_build_array(jsonb_build_object('method', 'password', 'timestamp', extract(epoch from now())::bigint)))::text, true);
  if public.nohut_change_login(d1, 'syn_pboss2', repeat('c', 43), '33445')->>'status' <> 'ok'
    or (select email from auth.users where id = boss) <> 'synthetic-owner2@example.invalid' then raise exception 'owner'; end if;
end $$;
rollback;
