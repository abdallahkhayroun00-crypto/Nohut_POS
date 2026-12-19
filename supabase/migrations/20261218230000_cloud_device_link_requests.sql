-- Owner 2026-12-18: one cloud-only Android app (Personel + Yönetici). A new
-- person types username + 5-digit PIN; the account waits until someone
-- approves it in seconds on the Nohut POS (Windows agent) or on an already
-- signed-in Yönetici phone. Additive only: one new table, new functions.
--
-- The provider account is created here (not by open GoTrue sign-up) so the
-- flow does not depend on the project's sign-up / e-mail settings. Such an
-- account has NO access: no app_users row, so every authorised RPC answers
-- unknown_user until it is approved.

create table nohut_private.cloud_link_requests (
  request_id uuid primary key default extensions.gen_random_uuid(),
  restaurant_id uuid not null references nohut_private.restaurants(restaurant_id),
  user_id uuid not null unique,
  username text not null check (username ~ '^[a-z0-9][a-z0-9._-]{2,31}$'),
  client text not null check (client in ('personel', 'yonetici')),
  device_label text not null default '',
  state text not null default 'pending' check (state in ('pending', 'approved', 'rejected')),
  requested_at timestamptz not null default now(),
  decided_at timestamptz,
  decided_by text,
  role_template text,
  pos_employee_id integer
);
create index cloud_link_requests_pending on nohut_private.cloud_link_requests(restaurant_id, requested_at) where state = 'pending';
alter table nohut_private.cloud_link_requests enable row level security;
alter table nohut_private.cloud_link_requests force row level security;
revoke all on nohut_private.cloud_link_requests from public, anon, authenticated, service_role;

-- Username from the provider e-mail (<username>@users.nohut.invalid).
create function nohut_private.link_username(p_user_id uuid) returns text
language sql stable security definer set search_path = '' as $$
  select lower(split_part(u.email, '@', 1)) from auth.users u
   where u.id = p_user_id and lower(split_part(u.email, '@', 2)) = 'users.nohut.invalid'
$$;
revoke all on function nohut_private.link_username(uuid) from public, anon, authenticated;

-- Creates the provider account for a new username. p_password is the value
-- the BFF derives from the PIN (PBKDF2, base64url, 43 chars); it is stored
-- only as a bcrypt hash, the same format GoTrue uses.
create function public.nohut_link_create_account(p_username text, p_password text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  uname text := lower(trim(coalesce(p_username, '')));
  mail text;
  uid uuid := extensions.gen_random_uuid();
  recent integer;
begin
  if uname !~ '^[a-z0-9][a-z0-9._-]{2,31}$' or coalesce(p_password, '') !~ '^[A-Za-z0-9_-]{43}$' then
    return 'invalid';
  end if;
  mail := uname || '@users.nohut.invalid';
  if exists (select 1 from auth.users u where lower(u.email) = mail) then return 'taken'; end if;
  -- Unapproved accounts are capped so the endpoint cannot be used to flood Auth.
  select count(*) into recent from auth.users u
   where u.created_at > now() - interval '1 hour'
     and lower(split_part(u.email, '@', 2)) = 'users.nohut.invalid'
     and not exists (select 1 from nohut_private.app_users a where a.user_id = u.id);
  if recent >= 20 then return 'too_many_attempts'; end if;
  insert into auth.users(instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, recovery_token, email_change_token_new, email_change)
  values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', mail,
      extensions.crypt(p_password, extensions.gen_salt('bf', 10)), now(),
      '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, now(), now(), '', '', '', '');
  insert into auth.identities(provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (uid::text, uid, jsonb_build_object('sub', uid::text, 'email', mail, 'email_verified', true), 'email', now(), now(), now());
  return 'created';
end $$;
revoke all on function public.nohut_link_create_account(text, text) from public;
grant execute on function public.nohut_link_create_account(text, text) to anon, authenticated;

-- Phone side (signed-in provider account, maybe not yet a member):
-- creates or reads its request. approved / pending / rejected / inactive.
create function public.nohut_link_request(p_client text, p_label text default '')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  uname text := nohut_private.link_username(auth.uid());
  u nohut_private.app_users;
  r nohut_private.cloud_link_requests;
  rid uuid;
  n integer;
begin
  if uid is null or uname is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if p_client not in ('personel', 'yonetici') then raise exception 'client_not_allowed' using errcode = '42501'; end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if found then
    return jsonb_build_object('status', case when u.active then 'approved' else 'inactive' end,
                              'role', u.role_template);
  end if;
  select * into r from nohut_private.cloud_link_requests where user_id = uid for update;
  if found then
    if r.state = 'pending' then
      if r.client <> p_client then
        update nohut_private.cloud_link_requests set client = p_client, requested_at = now() where user_id = uid;
      end if;
      return jsonb_build_object('status', 'pending');
    end if;
    -- A rejected person may ask again after two minutes.
    if r.state = 'rejected' and r.decided_at > now() - interval '2 minutes' then
      return jsonb_build_object('status', 'rejected');
    end if;
    update nohut_private.cloud_link_requests
       set state = 'pending', client = p_client, device_label = left(coalesce(p_label, ''), 60),
           requested_at = now(), decided_at = null, decided_by = null, role_template = null, pos_employee_id = null
     where user_id = uid;
    return jsonb_build_object('status', 'pending');
  end if;
  select count(*), min(restaurant_id::text)::uuid into n, rid from nohut_private.restaurants;
  if n <> 1 then return jsonb_build_object('status', 'not_available'); end if;
  if (select count(*) from nohut_private.cloud_link_requests where restaurant_id = rid and state = 'pending') >= 30 then
    return jsonb_build_object('status', 'too_many_attempts');
  end if;
  insert into nohut_private.cloud_link_requests(restaurant_id, user_id, username, client, device_label)
  values (rid, uid, uname, p_client, left(coalesce(p_label, ''), 60));
  insert into nohut_private.security_audit(restaurant_id, action, detail)
  values (rid, 'cloud_link.requested', jsonb_build_object('username', uname, 'client', p_client));
  return jsonb_build_object('status', 'pending');
end $$;
revoke all on function public.nohut_link_request(text, text) from public, anon;
grant execute on function public.nohut_link_request(text, text) to authenticated;

create function nohut_private.link_pending(p_restaurant_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'requestId', r.request_id, 'username', r.username, 'client', r.client,
      'role', case r.client when 'yonetici' then 'Yönetici' else 'Personel' end,
      'label', r.device_label, 'requestedAt', r.requested_at) order by r.requested_at), '[]'::jsonb)
    from nohut_private.cloud_link_requests r
   where r.restaurant_id = p_restaurant_id and r.state = 'pending'
     and r.requested_at > now() - interval '1 day'
$$;
revoke all on function nohut_private.link_pending(uuid) from public, anon, authenticated;

create function nohut_private.link_decide(p_restaurant_id uuid, p_request_id uuid, p_approve boolean,
    p_role text, p_pos_employee_id integer, p_actor text, p_actor_user uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  r nohut_private.cloud_link_requests;
  role_t text;
begin
  select * into r from nohut_private.cloud_link_requests
   where request_id = p_request_id and restaurant_id = p_restaurant_id for update;
  if not found then return jsonb_build_object('status', 'not_found'); end if;
  if r.state <> 'pending' then return jsonb_build_object('status', r.state); end if;
  if not coalesce(p_approve, false) then
    update nohut_private.cloud_link_requests set state = 'rejected', decided_at = now(), decided_by = p_actor
     where request_id = r.request_id;
    insert into nohut_private.security_audit(restaurant_id, actor_user_id, action, detail)
    values (p_restaurant_id, p_actor_user, 'cloud_link.rejected', jsonb_build_object('username', r.username, 'by', p_actor));
    return jsonb_build_object('status', 'rejected');
  end if;
  role_t := coalesce(nullif(p_role, ''), case r.client when 'yonetici' then 'Yönetici' else 'Personel' end);
  if role_t not in ('Personel', 'Müdür', 'Yönetici', 'Muhasebe') then
    raise exception 'invalid_role_template' using errcode = '22023';
  end if;
  if p_pos_employee_id is not null and exists (
      select 1 from nohut_private.app_users a
       where a.restaurant_id = p_restaurant_id and a.pos_employee_id = p_pos_employee_id and a.active) then
    return jsonb_build_object('status', 'employee_already_linked');
  end if;
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner, active)
  values (r.user_id, p_restaurant_id, r.username, p_pos_employee_id, role_t, false, true);
  insert into nohut_private.user_grants(user_id, operation_id, granted_by)
  select r.user_id, c.operation_id, p_actor_user
    from nohut_private.operation_catalogue c
   where c.sensitivity <> 'ownerOnly' and role_t = any(c.default_roles)
  on conflict do nothing;
  update nohut_private.cloud_link_requests
     set state = 'approved', decided_at = now(), decided_by = p_actor, role_template = role_t, pos_employee_id = p_pos_employee_id
   where request_id = r.request_id;
  insert into nohut_private.security_audit(restaurant_id, actor_user_id, action, target_user_id, detail)
  values (p_restaurant_id, p_actor_user, 'cloud_link.approved', r.user_id,
          jsonb_build_object('username', r.username, 'role_template', role_t, 'pos_employee_id', p_pos_employee_id, 'by', p_actor));
  return jsonb_build_object('status', 'approved', 'username', r.username, 'role', role_t);
end $$;
revoke all on function nohut_private.link_decide(uuid, uuid, boolean, text, integer, text, uuid) from public, anon, authenticated;

-- Nohut POS (Windows agent token): list and decide.
create function public.nohut_agent_link_requests(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare ag nohut_private.windows_agents;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  return jsonb_build_object('status', 'ok', 'requests', nohut_private.link_pending(ag.restaurant_id));
end $$;
revoke all on function public.nohut_agent_link_requests(text) from public;
grant execute on function public.nohut_agent_link_requests(text) to anon, authenticated;

create function public.nohut_agent_decide_link(p_token text, p_request_id uuid, p_approve boolean,
    p_role text default null, p_pos_employee_id integer default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare ag nohut_private.windows_agents;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  return nohut_private.link_decide(ag.restaurant_id, p_request_id, p_approve, p_role, p_pos_employee_id, 'windows', null);
end $$;
revoke all on function public.nohut_agent_decide_link(text, uuid, boolean, text, integer) from public;
grant execute on function public.nohut_agent_decide_link(text, uuid, boolean, text, integer) to anon, authenticated;

-- Signed-in phone with staff.manage (owner or Yönetici). Only the owner may
-- make someone else a Yönetici from a phone.
create function public.nohut_link_requests(p_device_id uuid, p_client text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u nohut_private.app_users;
  v text;
begin
  select * into u from nohut_private.app_users where user_id = auth.uid();
  if not found then return jsonb_build_object('status', 'unknown_user'); end if;
  v := nohut_private.authorize(auth.uid(), nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
                               p_device_id, p_client, 'staff.manage', u.permission_version);
  if v <> 'ok' then return jsonb_build_object('status', v); end if;
  return jsonb_build_object('status', 'ok', 'requests', nohut_private.link_pending(u.restaurant_id));
end $$;
revoke all on function public.nohut_link_requests(uuid, text) from public, anon;
grant execute on function public.nohut_link_requests(uuid, text) to authenticated;

create function public.nohut_decide_link(p_device_id uuid, p_client text, p_request_id uuid, p_approve boolean,
    p_role text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u nohut_private.app_users;
  v text;
  r nohut_private.cloud_link_requests;
  role_t text;
begin
  select * into u from nohut_private.app_users where user_id = auth.uid();
  if not found then return jsonb_build_object('status', 'unknown_user'); end if;
  v := nohut_private.authorize(auth.uid(), nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
                               p_device_id, p_client, 'staff.manage', u.permission_version);
  if v <> 'ok' then return jsonb_build_object('status', v); end if;
  select * into r from nohut_private.cloud_link_requests where request_id = p_request_id and restaurant_id = u.restaurant_id;
  if not found then return jsonb_build_object('status', 'not_found'); end if;
  role_t := coalesce(nullif(p_role, ''), case r.client when 'yonetici' then 'Yönetici' else 'Personel' end);
  if coalesce(p_approve, false) and role_t = 'Yönetici' and not u.is_owner then
    return jsonb_build_object('status', 'forbidden');
  end if;
  return nohut_private.link_decide(u.restaurant_id, p_request_id, p_approve, role_t, null, 'phone:' || u.username, u.user_id);
end $$;
revoke all on function public.nohut_decide_link(uuid, text, uuid, boolean, text) from public, anon;
grant execute on function public.nohut_decide_link(uuid, text, uuid, boolean, text) to authenticated;
