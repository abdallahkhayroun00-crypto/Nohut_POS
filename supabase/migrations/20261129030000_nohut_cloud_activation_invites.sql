-- Cloud Activation Invites (6-char mixed alphanumeric, Personel & Yönetici)
-- Owner directive (2026-11-29, PR #62/#64 comments 7255984732, 7255997423, 7256007175):
-- * Exact 6-character mixed alphanumeric one-time activation code (letters + digits,
--   no hyphen or spaces, e.g. K7M2P9) generated via CSPRNG (pgcrypto gen_random_bytes).
-- * Verifier-only storage (bcrypt via pgcrypto); plaintext code returned once at issue
--   and NEVER stored or logged in security_audit.
-- * Bound to (restaurant_id, pos_employee_id, username), preserving existing employee
--   identity and historical Mesai/Vardiya/Maaş/payments/performance records.
-- * Supports both Personel and Yönetici (no separate Finans activation code; finance
--   access uses the authenticated session and explicit role/user grants).
-- * Single-use, expiry (default 72h), 5-attempt per-invite lockout, and server-side
--   15-minute sliding-window throttling per (restaurant_id, username).
-- * Compatible with existing 8-char invites until expiry via code normalization.
begin;

create table nohut_private.cloud_activation_invites (
  invite_id uuid primary key default extensions.gen_random_uuid(),
  restaurant_id uuid not null references nohut_private.restaurants,
  username text not null check (username ~ '^[a-z0-9][a-z0-9._-]{2,31}$'),
  pos_employee_id integer not null check (pos_employee_id > 0),
  role_template text not null check (role_template in ('Personel', 'Müdür', 'Yönetici', 'Muhasebe')),
  grants text[] not null default '{}'::text[],
  code_verifier text not null check (length(code_verifier) >= 20),
  created_by uuid not null references nohut_private.app_users(user_id),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  failed_attempts integer not null default 0 check (failed_attempts >= 0),
  max_attempts integer not null default 5 check (max_attempts between 1 and 10),
  consumed_at timestamptz,
  consumed_by_user_id uuid references nohut_private.app_users(user_id),
  revoked_at timestamptz,
  check (expires_at > created_at)
);

create index cloud_activation_invites_lookup_idx
  on nohut_private.cloud_activation_invites (restaurant_id, username, created_at desc)
  where consumed_at is null and revoked_at is null;

create unique index cloud_activation_invites_one_active_emp_idx
  on nohut_private.cloud_activation_invites (restaurant_id, pos_employee_id)
  where consumed_at is null and revoked_at is null;

create table nohut_private.cloud_activation_attempts (
  attempt_id bigint generated always as identity primary key,
  restaurant_id uuid not null references nohut_private.restaurants,
  username text not null,
  at timestamptz not null default now(),
  succeeded boolean not null default false
);

create index cloud_activation_attempts_window_idx
  on nohut_private.cloud_activation_attempts (restaurant_id, username, at desc);

do $$
declare t text;
begin
  foreach t in array array['cloud_activation_invites', 'cloud_activation_attempts'] loop
    execute format('alter table nohut_private.%I enable row level security', t);
    execute format('alter table nohut_private.%I force row level security', t);
    execute format('create policy %I on nohut_private.%I for all to %I using(true) with check(true)',
      t || '_owner', t, current_user);
    execute format('revoke all on table nohut_private.%I from public, anon, authenticated, service_role', t);
  end loop;
end $$;

-- CSPRNG generator for exact 6-character mixed alphanumeric codes (no 0/O/1/I/L,
-- guaranteed at least 1 letter AND at least 1 digit, no hyphen or spaces).
create function nohut_private.generate_six_char_activation_code()
returns text language plpgsql volatile security invoker set search_path = '' as $$
declare
  alphabet constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  alpha_len constant integer := length(alphabet);
  rnd bytea;
  candidate text;
  i integer;
  idx integer;
  tries integer := 0;
begin
  loop
    tries := tries + 1;
    if tries > 64 then
      raise exception 'activation_code_generation_failed' using errcode = 'P0001';
    end if;
    rnd := extensions.gen_random_bytes(6);
    candidate := '';
    for i in 0..5 loop
      idx := (get_byte(rnd, i) % alpha_len) + 1;
      candidate := candidate || substr(alphabet, idx, 1);
    end loop;
    if candidate ~ '[A-Z]' and candidate ~ '[0-9]' then
      return candidate;
    end if;
  end loop;
end $$;
revoke all on function nohut_private.generate_six_char_activation_code()
  from public, anon, authenticated, service_role;

create function nohut_private.normalize_activation_code(p_raw text)
returns text language sql immutable strict set search_path = '' as $$
  select upper(regexp_replace(p_raw, '[^A-Za-z0-9]', '', 'g'))
$$;
revoke all on function nohut_private.normalize_activation_code(text)
  from public, anon, authenticated, service_role;

-- Owner-only (aal2 MFA) invite issuance bound to existing stable pos_employee_id.
create function public.nohut_issue_cloud_activation_invite(
  p_username text,
  p_pos_employee_id integer,
  p_role_template text,
  p_grants text[] default null,
  p_expires_hours integer default 72
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor nohut_private.app_users;
  uname text := lower(trim(coalesce(p_username, '')));
  eff_grants text[];
  bad_grant text;
  raw_code text;
  verifier text;
  exp_at timestamptz;
  inv_id uuid;
begin
  select * into actor from nohut_private.app_users where user_id = auth.uid() and active;
  if not found or not actor.is_owner then
    raise exception 'owner_required' using errcode = '42501';
  end if;
  if public.nohut_jwt_claim('aal') is distinct from 'aal2' then
    raise exception 'mfa_required' using errcode = '42501';
  end if;
  if uname !~ '^[a-z0-9][a-z0-9._-]{2,31}$' then
    raise exception 'invalid_username' using errcode = '22023';
  end if;
  if p_pos_employee_id is null or p_pos_employee_id <= 0 then
    raise exception 'invalid_employee_id' using errcode = '22023';
  end if;
  if p_role_template not in ('Personel', 'Müdür', 'Yönetici', 'Muhasebe') then
    raise exception 'invalid_role_template' using errcode = '22023';
  end if;
  if p_expires_hours is null or p_expires_hours < 1 or p_expires_hours > 168 then
    raise exception 'invalid_expiry' using errcode = '22023';
  end if;

  -- Refuse binding an employee already linked to an active cloud account with a different username.
  if exists (
    select 1 from nohut_private.app_users u
     where u.restaurant_id = actor.restaurant_id
       and u.pos_employee_id = p_pos_employee_id
       and u.active
       and u.username <> uname
  ) then
    raise exception 'employee_already_linked' using errcode = '23505';
  end if;

  -- Refuse taking a username owned by a different employee.
  if exists (
    select 1 from nohut_private.app_users u
     where u.restaurant_id = actor.restaurant_id
       and u.username = uname
       and u.pos_employee_id is distinct from p_pos_employee_id
  ) then
    raise exception 'username_taken' using errcode = '23505';
  end if;

  if p_grants is null then
    select coalesce(array_agg(c.operation_id order by c.operation_id), '{}'::text[])
      into eff_grants
      from nohut_private.operation_catalogue c
     where c.sensitivity <> 'ownerOnly'
       and p_role_template = any(c.default_roles);
  else
    select g into bad_grant
      from unnest(p_grants) g
      left join nohut_private.operation_catalogue c on c.operation_id = g
     where c.operation_id is null or c.sensitivity = 'ownerOnly'
     limit 1;
    if bad_grant is not null then
      raise exception 'invalid_or_owner_only_grant: %', bad_grant using errcode = '42501';
    end if;
    select coalesce(array_agg(distinct g order by g), '{}'::text[]) into eff_grants from unnest(p_grants) g;
  end if;

  -- Revoke any prior pending invite for this employee or username.
  update nohut_private.cloud_activation_invites
     set revoked_at = now()
   where restaurant_id = actor.restaurant_id
     and consumed_at is null
     and revoked_at is null
     and (pos_employee_id = p_pos_employee_id or username = uname);

  raw_code := nohut_private.generate_six_char_activation_code();
  verifier := extensions.crypt(raw_code, extensions.gen_salt('bf', 10));
  exp_at := now() + make_interval(hours => p_expires_hours);

  insert into nohut_private.cloud_activation_invites(
    restaurant_id, username, pos_employee_id, role_template, grants,
    code_verifier, created_by, expires_at
  ) values (
    actor.restaurant_id, uname, p_pos_employee_id, p_role_template, eff_grants,
    verifier, actor.user_id, exp_at
  ) returning invite_id into inv_id;

  insert into nohut_private.security_audit(restaurant_id, actor_user_id, action, detail)
  values (
    actor.restaurant_id, actor.user_id, 'cloud_invite.issued',
    jsonb_build_object(
      'invite_id', inv_id,
      'username', uname,
      'pos_employee_id', p_pos_employee_id,
      'role_template', p_role_template,
      'expires_at', exp_at
    )
  );

  return jsonb_build_object(
    'invite_id', inv_id,
    'username', uname,
    'pos_employee_id', p_pos_employee_id,
    'role_template', p_role_template,
    'code', raw_code,
    'expires_at', exp_at
  );
end $$;
revoke all on function public.nohut_issue_cloud_activation_invite(text, integer, text, text[], integer)
  from public, anon, authenticated, service_role;
grant execute on function public.nohut_issue_cloud_activation_invite(text, integer, text, text[], integer)
  to authenticated;

-- Private BFF/service-layer invite consumption: works for BOTH Personel and Yönetici,
-- binds provider user UUID to existing stable pos_employee_id, seeds grants, enrolls
-- trusted device + 5-digit PIN, and enforces single-use, expiry, attempt limit & throttling.
create function nohut_private.consume_cloud_activation_invite(
  p_restaurant_id uuid,
  p_username text,
  p_code text,
  p_provider_user_id uuid,
  p_device_id uuid,
  p_session_id uuid,
  p_client text,
  p_pin text,
  p_device_label text default ''
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uname text := lower(trim(coalesce(p_username, '')));
  norm_code text := nohut_private.normalize_activation_code(coalesce(p_code, ''));
  inv nohut_private.cloud_activation_invites;
  recent_fails integer;
  dummy_hash constant text := '$2a$10$N9qo8uLOickgx2ZMRZoMyeIjZAgcfl7p92ldGxad68LJZdL17lhWy';
  matched boolean;
  existing_user nohut_private.app_users;
  op text;
begin
  if p_restaurant_id is null or p_provider_user_id is null or p_device_id is null or p_session_id is null then
    raise exception 'invalid_activation' using errcode = '42501';
  end if;
  if p_client not in ('personel', 'yonetici') then
    raise exception 'client_not_allowed' using errcode = '42501';
  end if;

  -- Sliding-window server-side throttling: max 10 failed attempts per 15 min per (restaurant, username).
  select count(*) into recent_fails
    from nohut_private.cloud_activation_attempts a
   where a.restaurant_id = p_restaurant_id
     and a.username = uname
     and not a.succeeded
     and a.at > now() - interval '15 minutes';
  -- Failures are RETURNED (never raised): a raised exception would roll back the
  -- attempt rows and failed_attempts increments, so the lock and the throttle
  -- would never engage.
  if recent_fails >= 10 then
    return jsonb_build_object('status', 'too_many_attempts');
  end if;

  -- Accept 6-char mixed alphanumeric new codes AND legacy 8-char codes until expiry.
  if length(norm_code) not in (6, 8) or norm_code !~ '^[A-Z0-9]+$' then
    insert into nohut_private.cloud_activation_attempts(restaurant_id, username, succeeded)
    values (p_restaurant_id, uname, false);
    return jsonb_build_object('status', 'invalid_activation');
  end if;

  select * into inv
    from nohut_private.cloud_activation_invites i
   where i.restaurant_id = p_restaurant_id
     and i.username = uname
     and i.consumed_at is null
     and i.revoked_at is null
   order by i.created_at desc
   limit 1
   for update;

  -- Constant-work bcrypt comparison even when invite is absent.
  matched := (extensions.crypt(norm_code, coalesce(inv.code_verifier, dummy_hash)) = coalesce(inv.code_verifier, ''));

  if not found
     or not matched
     or inv.failed_attempts >= inv.max_attempts
     or inv.expires_at <= now() then
    insert into nohut_private.cloud_activation_attempts(restaurant_id, username, succeeded)
    values (p_restaurant_id, uname, false);
    if found then
      update nohut_private.cloud_activation_invites
         set failed_attempts = failed_attempts + 1
       where invite_id = inv.invite_id;
      insert into nohut_private.security_audit(restaurant_id, action, detail)
      values (p_restaurant_id, 'cloud_invite.failed', jsonb_build_object('invite_id', inv.invite_id, 'username', uname));
    end if;
    return jsonb_build_object('status', 'invalid_activation');
  end if;

  -- Ensure stable (restaurant_id, pos_employee_id) linkage without duplicating employees.
  select * into existing_user
    from nohut_private.app_users u
   where u.restaurant_id = p_restaurant_id
     and u.pos_employee_id = inv.pos_employee_id
   for update;

  if found then
    if existing_user.user_id <> p_provider_user_id then
      raise exception 'employee_already_linked' using errcode = '23505';
    end if;
    if not existing_user.active then
      raise exception 'inactive' using errcode = '42501';
    end if;
  else
    insert into nohut_private.app_users(
      user_id, restaurant_id, username, pos_employee_id, role_template, is_owner, active
    ) values (
      p_provider_user_id, p_restaurant_id, inv.username, inv.pos_employee_id, inv.role_template, false, true
    );
  end if;

  -- Seed explicit grants (never ownerOnly).
  delete from nohut_private.user_grants where user_id = p_provider_user_id;
  foreach op in array inv.grants loop
    insert into nohut_private.user_grants(user_id, operation_id, granted_by)
    select p_provider_user_id, c.operation_id, inv.created_by
      from nohut_private.operation_catalogue c
     where c.operation_id = op and c.sensitivity <> 'ownerOnly'
    on conflict do nothing;
  end loop;

  -- Enroll trusted device + 5-digit PIN using existing canonical auth control plane.
  perform nohut_private.enroll_device(p_provider_user_id, p_device_id, p_session_id, p_client, coalesce(p_device_label, ''));
  perform nohut_private.set_pin(p_provider_user_id, p_device_id, p_session_id, p_pin);

  -- Mark invite consumed atomically (single-use).
  update nohut_private.cloud_activation_invites
     set consumed_at = now(),
         consumed_by_user_id = p_provider_user_id
   where invite_id = inv.invite_id
     and consumed_at is null;

  insert into nohut_private.cloud_activation_attempts(restaurant_id, username, succeeded)
  values (p_restaurant_id, uname, true);

  insert into nohut_private.security_audit(restaurant_id, actor_user_id, action, target_user_id, detail)
  values (
    p_restaurant_id, p_provider_user_id, 'cloud_invite.activated', p_provider_user_id,
    jsonb_build_object(
      'invite_id', inv.invite_id,
      'pos_employee_id', inv.pos_employee_id,
      'role_template', inv.role_template,
      'client', p_client
    )
  );

  return jsonb_build_object(
    'status', 'activated',
    'user_id', p_provider_user_id,
    'username', inv.username,
    'pos_employee_id', inv.pos_employee_id,
    'role_template', inv.role_template,
    'client', p_client
  );
end $$;
revoke all on function nohut_private.consume_cloud_activation_invite(uuid, text, text, uuid, uuid, uuid, text, text, text)
  from public, anon, authenticated, service_role;

-- Owner-only (aal2 MFA) revoke invite.
create function public.nohut_revoke_cloud_activation_invite(p_invite_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor nohut_private.app_users;
begin
  select * into actor from nohut_private.app_users where user_id = auth.uid() and active;
  if not found or not actor.is_owner then
    raise exception 'owner_required' using errcode = '42501';
  end if;
  if public.nohut_jwt_claim('aal') is distinct from 'aal2' then
    raise exception 'mfa_required' using errcode = '42501';
  end if;
  update nohut_private.cloud_activation_invites
     set revoked_at = now()
   where invite_id = p_invite_id
     and restaurant_id = actor.restaurant_id
     and consumed_at is null
     and revoked_at is null;
  if not found then
    return jsonb_build_object('status', 'not_found');
  end if;
  insert into nohut_private.security_audit(restaurant_id, actor_user_id, action, detail)
  values (actor.restaurant_id, actor.user_id, 'cloud_invite.revoked', jsonb_build_object('invite_id', p_invite_id));
  return jsonb_build_object('status', 'revoked', 'invite_id', p_invite_id);
end $$;
revoke all on function public.nohut_revoke_cloud_activation_invite(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.nohut_revoke_cloud_activation_invite(uuid)
  to authenticated;

-- Owner-only invite listing (never returns code_verifier or plaintext code).
create function public.nohut_list_cloud_activation_invites()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor nohut_private.app_users;
begin
  select * into actor from nohut_private.app_users where user_id = auth.uid() and active;
  if not found or not actor.is_owner then
    raise exception 'owner_required' using errcode = '42501';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'invite_id', i.invite_id,
      'username', i.username,
      'pos_employee_id', i.pos_employee_id,
      'role_template', i.role_template,
      'created_at', i.created_at,
      'expires_at', i.expires_at,
      'failed_attempts', i.failed_attempts,
      'max_attempts', i.max_attempts,
      'status', case
        when i.consumed_at is not null then 'consumed'
        when i.revoked_at is not null then 'revoked'
        when i.expires_at <= now() or i.failed_attempts >= i.max_attempts then 'expired'
        else 'pending'
      end
    ) order by i.created_at desc), '[]'::jsonb)
    from nohut_private.cloud_activation_invites i
    where i.restaurant_id = actor.restaurant_id
  );
end $$;
revoke all on function public.nohut_list_cloud_activation_invites()
  from public, anon, authenticated, service_role;
grant execute on function public.nohut_list_cloud_activation_invites()
  to authenticated;

-- Public activation entry for Personel/Yönetici apps. Identity (the freshly created
-- provider account) comes ONLY from the JWT; the restaurant is derived from the
-- pending invite for the username and must be unambiguous. Failures are returned
-- (never raised) so that attempt counters persist.
create function public.nohut_activate_account(
  p_username text, p_code text, p_device_id uuid, p_client text, p_pin text, p_device_label text default ''
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  uname text := lower(trim(coalesce(p_username, '')));
  rid uuid;
  n integer;
begin
  if uid is null or sid is null then raise exception 'invalid_activation' using errcode = '42501'; end if;
  select count(distinct restaurant_id), min(restaurant_id::text)::uuid into n, rid
    from nohut_private.cloud_activation_invites
   where username = uname and consumed_at is null and revoked_at is null;
  if n <> 1 then return jsonb_build_object('status', 'invalid_activation'); end if;
  return nohut_private.consume_cloud_activation_invite(rid, uname, p_code, uid, p_device_id, sid, p_client, p_pin, coalesce(p_device_label, ''));
end $$;
revoke all on function public.nohut_activate_account(text, text, uuid, text, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.nohut_activate_account(text, text, uuid, text, text, text) to authenticated;

commit;
