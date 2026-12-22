-- Owner 2026-12-22 ("full access, full info that we can now and edit"): the
-- Personel section of Nohut POS also edits a person's details (birthday, phone,
-- e-mail, IBAN, emergency contact, photo link). Same checks as the phone form.
-- Only functions; no row is read, changed or deleted here.

-- Everyone with an active, linked account is listed, also before writing anything.
create or replace function public.nohut_agent_staff_profiles(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare ag nohut_private.windows_agents;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  return jsonb_build_object('status', 'ok', 'profiles', (select coalesce(jsonb_agg(nohut_private.staff_profile_json(u.user_id) order by u.username), '[]'::jsonb)
    from nohut_private.app_users u
   where u.restaurant_id = ag.restaurant_id and u.active and u.pos_employee_id is not null));
end $$;

-- p_expected is the updatedAt the POS showed (null: nothing written yet), so a
-- change the person made on the phone meanwhile is never overwritten.
create function public.nohut_agent_staff_profile_save(p_token text, p_employee_id integer, p_profile jsonb, p_expected timestamptz)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ag nohut_private.windows_agents;
  target uuid;
  seen timestamptz;
  f jsonb := '{}'::jsonb;
  k text;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  if p_profile is null or jsonb_typeof(p_profile) <> 'object' then raise exception 'invalid profile' using errcode = '22023'; end if;
  select u.user_id into target from nohut_private.app_users u
   where u.restaurant_id = ag.restaurant_id and u.active and u.pos_employee_id = p_employee_id
   order by u.is_owner desc, u.username limit 1 for update;
  if target is null then return jsonb_build_object('status', 'no_account'); end if;
  select p.updated_at into seen from nohut_private.staff_profiles p where p.user_id = target for update;
  if seen is distinct from p_expected then
    return jsonb_build_object('status', 'changed', 'profile', nohut_private.staff_profile_json(target));
  end if;
  foreach k in array array['birthDate', 'phone', 'email', 'iban', 'ibanName', 'emergencyName', 'emergencyPhone', 'photoUrl'] loop
    f := f || jsonb_build_object(k, nullif(btrim(coalesce(p_profile->>k, '')), ''));
  end loop;
  f := f || jsonb_build_object('iban', upper(regexp_replace(f->>'iban', '\s', '', 'g')),
    'phone', regexp_replace(f->>'phone', '[\s()-]', '', 'g'),
    'emergencyPhone', regexp_replace(f->>'emergencyPhone', '[\s()-]', '', 'g'));
  if f->>'iban' is not null and not nohut_private.iban_ok(f->>'iban') then return jsonb_build_object('status', 'invalid_iban'); end if;
  begin
    insert into nohut_private.staff_profiles(user_id, restaurant_id, birth_date, phone, email, iban, iban_name, emergency_name, emergency_phone, photo_url)
    values (target, ag.restaurant_id, (f->>'birthDate')::date, f->>'phone', f->>'email', f->>'iban', f->>'ibanName', f->>'emergencyName', f->>'emergencyPhone', f->>'photoUrl')
    on conflict (user_id) do update set birth_date = excluded.birth_date, phone = excluded.phone, email = excluded.email, iban = excluded.iban,
      iban_name = excluded.iban_name, emergency_name = excluded.emergency_name, emergency_phone = excluded.emergency_phone,
      photo_url = excluded.photo_url, updated_at = clock_timestamp();
  exception when check_violation or invalid_datetime_format or datetime_field_overflow then
    return jsonb_build_object('status', 'invalid');
  end;
  -- Who and when, never the values themselves.
  insert into nohut_private.security_audit(restaurant_id, action, target_user_id, detail)
  values (ag.restaurant_id, 'staff_profile.pos_edit', target, jsonb_build_object('employeeId', p_employee_id));
  return jsonb_build_object('status', 'ok', 'profile', nohut_private.staff_profile_json(target));
end $$;

revoke all on function public.nohut_agent_staff_profile_save(text, integer, jsonb, timestamptz) from public, anon, authenticated, service_role;
grant execute on function public.nohut_agent_staff_profile_save(text, integer, jsonb, timestamptz) to anon;
