-- Nohut POS edits a person's details: same checks, no lost phone edit, no other restaurant.
begin;
do $$
declare
  r1 uuid := gen_random_uuid(); r2 uuid := gen_random_uuid(); ep uuid := gen_random_uuid();
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); x uuid := gen_random_uuid();
  token text := repeat('e', 64); res jsonb; stamp timestamptz; refused boolean := false;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1), (r2);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner, active) values
    (a, r1, 'syn_ped_a', 901, 'Personel', false, true), (b, r1, 'syn_ped_gone', 902, 'Personel', false, false),
    (x, r2, 'syn_ped_other', 903, 'Personel', false, true);
  insert into nohut_private.windows_agents(restaurant_id, authority_epoch, windows_device_id, token_sha256, expires_at)
    values (r1, ep, gen_random_uuid(), sha256(convert_to(token, 'UTF8')), now() + interval '1 day');

  res := public.nohut_agent_staff_profiles(token);
  if jsonb_array_length(res->'profiles') <> 1 or res #>> '{profiles,0,username}' <> 'syn_ped_a' then raise exception 'list: %', res; end if;

  res := public.nohut_agent_staff_profile_save(token, 901, '{"phone":"0555 000 00 00","birthDate":"1999-05-04","iban":"tr33 0006 1005 1978 6457 8413 26"}', null);
  if res->>'status' <> 'ok' or res #>> '{profile,phone}' <> '05550000000' or res #>> '{profile,iban}' <> 'TR330006100519786457841326' then raise exception 'save: %', res; end if;
  stamp := (res #>> '{profile,updatedAt}')::timestamptz;

  -- The screen was older than the person's own change: refused, nothing written.
  res := public.nohut_agent_staff_profile_save(token, 901, '{"phone":"05551111111"}', null);
  if res->>'status' <> 'changed' or res #>> '{profile,phone}' <> '05550000000' then raise exception 'stale: %', res; end if;
  res := public.nohut_agent_staff_profile_save(token, 901, '{"iban":"TR000000000000000000000000"}', stamp);
  if res->>'status' <> 'invalid_iban' then raise exception 'iban: %', res; end if;
  res := public.nohut_agent_staff_profile_save(token, 901, '{"email":"yok"}', stamp);
  if res->>'status' <> 'invalid' then raise exception 'invalid: %', res; end if;
  -- An empty value clears the field.
  res := public.nohut_agent_staff_profile_save(token, 901, '{"phone":""}', stamp);
  if res->>'status' <> 'ok' or res #>> '{profile,phone}' is not null then raise exception 'clear: %', res; end if;

  if public.nohut_agent_staff_profile_save(token, 902, '{}', null)->>'status' <> 'no_account'
    or public.nohut_agent_staff_profile_save(token, 903, '{}', null)->>'status' <> 'no_account' then raise exception 'inactive or other restaurant'; end if;
  begin
    perform public.nohut_agent_staff_profile_save(repeat('d', 64), 901, '{}', null);
  exception when insufficient_privilege then refused := true;
  end;
  if not refused then raise exception 'wrong token'; end if;
  if exists (select 1 from nohut_private.security_audit where action = 'staff_profile.pos_edit' and detail::text ~ '0555') then raise exception 'values in audit'; end if;
  if has_function_privilege('authenticated', 'public.nohut_agent_staff_profile_save(text, integer, jsonb, timestamptz)', 'execute') then raise exception 'grant'; end if;
end $$;
rollback;
