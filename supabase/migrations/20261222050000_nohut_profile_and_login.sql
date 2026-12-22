-- Owner 2026-12-22, for the phones:
--  * "Bilgilerim": an employee writes their own birthday, phone, e-mail, IBAN,
--    emergency contact and the LINK of a photo (no file is uploaded).
--    Yönetici reads them (and copies the IBAN); Nohut POS shows them.
--  * PIN and username are changed from the APK / PWA with the current PIN.
-- New table and functions only; no order, payment, shift or grant changes.

create function nohut_private.iban_ok(p text) returns boolean
language plpgsql immutable set search_path = '' as $$
declare
  digits text := '';
  ch text;
  rest integer := 0;
begin
  if p is null or p !~ '^[A-Z]{2}[0-9]{2}[A-Z0-9]{11,30}$' or (left(p, 2) = 'TR' and p !~ '^TR[0-9]{24}$') then
    return false;
  end if;
  foreach ch in array string_to_array(substr(p, 5) || left(p, 4), null) loop
    digits := digits || case when ch ~ '[0-9]' then ch else (ascii(ch) - 55)::text end;
  end loop;
  foreach ch in array string_to_array(digits, null) loop
    rest := (rest * 10 + ch::integer) % 97;
  end loop;
  return rest = 1;
end $$;

create table nohut_private.staff_profiles (
  user_id uuid primary key references nohut_private.app_users(user_id) on delete cascade,
  restaurant_id uuid not null references nohut_private.restaurants,
  birth_date date check (birth_date between date '1930-01-01' and date '2020-12-31'),
  phone text check (phone ~ '^\+?[0-9]{7,15}$'),
  email text check (length(email) <= 254 and email ~* '^[^[:space:]@<>"]+@([a-z0-9-]+\.)+[a-z]{2,}$'),
  iban text check (nohut_private.iban_ok(iban)),
  iban_name text check (length(iban_name) between 2 and 80),
  emergency_name text check (length(emergency_name) between 2 and 80),
  emergency_phone text check (emergency_phone ~ '^\+?[0-9]{7,15}$'),
  photo_url text check (length(photo_url) <= 1500 and photo_url ~* '^https://([a-z0-9-]+\.)+[a-z]{2,}(/[^[:space:]"<>]*)?$'),
  updated_at timestamptz not null default now()
);
create index staff_profiles_restaurant_idx on nohut_private.staff_profiles(restaurant_id);
do $$ begin
  alter table nohut_private.staff_profiles enable row level security;
  alter table nohut_private.staff_profiles force row level security;
  execute format('create policy staff_profiles_owner on nohut_private.staff_profiles for all to %I using (true) with check (true)', current_user);
end $$;
revoke all on nohut_private.staff_profiles from public, anon, authenticated, service_role;

create function nohut_private.staff_profile_json(p_user uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('employeeId', u.pos_employee_id, 'username', u.username, 'role', u.role_template,
    'name', coalesce(e.display_name, u.username), 'birthDate', to_char(p.birth_date, 'YYYY-MM-DD'), 'phone', p.phone, 'email', p.email,
    'iban', p.iban, 'ibanName', p.iban_name, 'emergencyName', p.emergency_name, 'emergencyPhone', p.emergency_phone,
    'photoUrl', p.photo_url, 'updatedAt', p.updated_at)
    from nohut_private.app_users u
    left join nohut_private.staff_profiles p on p.user_id = u.user_id
    left join nohut_private.employee_source_ids i on i.restaurant_id = u.restaurant_id and i.local_id = u.pos_employee_id
    left join nohut_private.employees e on e.restaurant_id = i.restaurant_id and e.employee_id = i.employee_id
   where u.user_id = p_user
$$;

-- Own details; the team only for whoever manages staff or pays wages.
create function public.nohut_staff_profile_view(p_device_id uuid, p_client text, p_permission_version bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  boss boolean;
begin
  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  boss := nohut_private.authorize(uid, sid, p_device_id, p_client, 'staff.manage', p_permission_version) = 'ok'
    or nohut_private.authorize(uid, sid, p_device_id, p_client, 'payroll.manage', p_permission_version) = 'ok';
  return jsonb_build_object('status', 'ok', 'manage', boss, 'mine', nohut_private.staff_profile_json(uid),
    'team', case when boss then (select coalesce(jsonb_agg(nohut_private.staff_profile_json(x.user_id) order by x.username), '[]'::jsonb)
      from nohut_private.app_users x where x.restaurant_id = u.restaurant_id and x.active and x.pos_employee_id is not null) end);
end $$;

-- The whole form is sent; an empty value clears that field. Only one's own.
create function public.nohut_staff_profile_save(p_device_id uuid, p_client text, p_permission_version bigint, p_profile jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  u nohut_private.app_users;
  f jsonb := '{}'::jsonb;
  k text;
begin
  if nohut_private.authorize(uid, nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
      p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_profile is null or jsonb_typeof(p_profile) <> 'object' then raise exception 'invalid profile' using errcode = '22023'; end if;
  foreach k in array array['birthDate', 'phone', 'email', 'iban', 'ibanName', 'emergencyName', 'emergencyPhone', 'photoUrl'] loop
    f := f || jsonb_build_object(k, nullif(btrim(coalesce(p_profile->>k, '')), ''));
  end loop;
  f := f || jsonb_build_object('iban', upper(regexp_replace(f->>'iban', '\s', '', 'g')),
    'phone', regexp_replace(f->>'phone', '[\s()-]', '', 'g'),
    'emergencyPhone', regexp_replace(f->>'emergencyPhone', '[\s()-]', '', 'g'));
  if f->>'iban' is not null and not nohut_private.iban_ok(f->>'iban') then return jsonb_build_object('status', 'invalid_iban'); end if;
  select * into u from nohut_private.app_users where user_id = uid;
  begin
    insert into nohut_private.staff_profiles(user_id, restaurant_id, birth_date, phone, email, iban, iban_name, emergency_name, emergency_phone, photo_url)
    values (uid, u.restaurant_id, (f->>'birthDate')::date, f->>'phone', f->>'email', f->>'iban', f->>'ibanName', f->>'emergencyName', f->>'emergencyPhone', f->>'photoUrl')
    on conflict (user_id) do update set birth_date = excluded.birth_date, phone = excluded.phone, email = excluded.email, iban = excluded.iban,
      iban_name = excluded.iban_name, emergency_name = excluded.emergency_name, emergency_phone = excluded.emergency_phone,
      photo_url = excluded.photo_url, updated_at = now();
  exception when check_violation or invalid_datetime_format or datetime_field_overflow then
    return jsonb_build_object('status', 'invalid');
  end;
  return jsonb_build_object('status', 'ok', 'mine', nohut_private.staff_profile_json(uid));
end $$;

-- Nohut POS shows the same details next to the employee.
create function public.nohut_agent_staff_profiles(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare ag nohut_private.windows_agents;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  return jsonb_build_object('status', 'ok', 'profiles', (select coalesce(jsonb_agg(nohut_private.staff_profile_json(p.user_id)), '[]'::jsonb)
    from nohut_private.staff_profiles p join nohut_private.app_users u on u.user_id = p.user_id
   where p.restaurant_id = ag.restaurant_id and u.active and u.pos_employee_id is not null));
end $$;

-- ------------------------------------------------------------ PIN / username
-- The sign-in service has just checked the CURRENT PIN (a fresh password
-- sign-in, at most 5 minutes old) and derived p_password from the new
-- username + PIN. One transaction: sign-in name, credential, PIN of every phone.
create function public.nohut_change_login(p_device_id uuid, p_username text, p_password text, p_pin text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  claims jsonb := coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb);
  uname text := lower(btrim(coalesce(p_username, '')));
  u nohut_private.app_users;
  old_mail text;
  new_mail text;
begin
  if not nohut_private.recent_password_auth(claims, 300) then raise exception 'password_required' using errcode = '42501'; end if;
  if p_pin is null or p_pin !~ '^[0-9]{5}$' then raise exception 'weak_pin' using errcode = '22023'; end if;
  if coalesce(p_password, '') !~ '^[A-Za-z0-9_-]{43}$' or uname !~ '^[a-z0-9][a-z0-9._-]{2,31}$' then
    return jsonb_build_object('status', 'invalid');
  end if;
  if not exists (select 1 from nohut_private.sessions s join nohut_private.devices d using (device_id)
      where s.session_id = sid and s.user_id = uid and s.device_id = p_device_id and s.revoked_at is null and d.revoked_at is null) then
    raise exception 'session_revoked' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid and active for update;
  if not found then raise exception 'inactive' using errcode = '42501'; end if;
  select lower(a.email) into old_mail from auth.users a where a.id = uid for update;
  if uname <> u.username then
    new_mail := uname || '@users.nohut.invalid';
    if exists (select 1 from nohut_private.app_users a where lower(a.username) = uname and a.user_id <> uid)
      or exists (select 1 from auth.users a where lower(a.email) = new_mail and a.id <> uid)
      or exists (select 1 from nohut_private.cloud_activation_invites i where i.username = uname and i.consumed_at is null and i.revoked_at is null) then
      return jsonb_build_object('status', 'taken');
    end if;
    update nohut_private.app_users set username = uname where user_id = uid;
    update nohut_private.cloud_device_approvals set username = uname where user_id = uid;
    -- The owner keeps their real e-mail; everyone else signs in as name@.
    if old_mail like '%@users.nohut.invalid' then
      update auth.users set email = new_mail, updated_at = now() where id = uid;
      update auth.identities set identity_data = identity_data || jsonb_build_object('email', new_mail), updated_at = now()
       where user_id = uid and provider = 'email';
    end if;
  end if;
  update auth.users set encrypted_password = extensions.crypt(p_password, extensions.gen_salt('bf', 10)), updated_at = now() where id = uid;
  update nohut_private.devices set pin_verifier = extensions.crypt(p_pin, extensions.gen_salt('bf', 10)), pin_failed_count = 0
   where user_id = uid and revoked_at is null;
  insert into nohut_private.security_audit(restaurant_id, actor_user_id, action, target_user_id, detail)
  values (u.restaurant_id, uid, 'account.login_changed', uid, jsonb_build_object('from', u.username, 'to', uname));
  return jsonb_build_object('status', 'ok', 'username', uname);
end $$;

revoke all on function nohut_private.iban_ok(text), nohut_private.staff_profile_json(uuid),
  public.nohut_staff_profile_view(uuid, text, bigint), public.nohut_staff_profile_save(uuid, text, bigint, jsonb),
  public.nohut_agent_staff_profiles(text), public.nohut_change_login(uuid, text, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.nohut_staff_profile_view(uuid, text, bigint),
  public.nohut_staff_profile_save(uuid, text, bigint, jsonb),
  public.nohut_change_login(uuid, text, text, text) to authenticated;
grant execute on function public.nohut_agent_staff_profiles(text) to anon;
