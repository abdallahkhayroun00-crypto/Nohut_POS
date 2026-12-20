-- Owner 2026-12-20: "omer1" (the owner's existing account, provider e-mail
-- elsewhere) signed in from a phone, a second omer1 account was created and
-- its request could not be approved (unique username), so Onayla did nothing.
-- 1) A username that already belongs to a member never gets a new account.
-- 2) Approving a request whose name is already taken answers 'username_taken'
--    instead of failing. Nothing else changes; no data is rewritten.
create or replace function public.nohut_link_create_account(p_username text, p_password text)
returns text language plpgsql security definer set search_path = '' as $function$
declare
  uname text := lower(trim(coalesce(p_username, '')));
  mail text;
  uid uuid := extensions.gen_random_uuid();
  recent integer;
begin
  if uname !~ '^[a-z0-9][a-z0-9._-]{2,31}$' or coalesce(p_password, '') !~ '^[A-Za-z0-9_-]{43}$' then
    return 'invalid';
  end if;
  if exists (select 1 from nohut_private.app_users a where lower(a.username) = uname) then return 'taken'; end if;
  mail := uname || '@users.nohut.invalid';
  if exists (select 1 from auth.users u where lower(u.email) = mail) then return 'taken'; end if;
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
end $function$;

create or replace function nohut_private.link_decide(p_restaurant_id uuid, p_request_id uuid, p_approve boolean,
    p_role text, p_pos_employee_id integer, p_actor text, p_actor_user uuid)
returns jsonb language plpgsql security definer set search_path = '' as $function$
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
  if exists (select 1 from nohut_private.app_users a
              where a.restaurant_id = p_restaurant_id and lower(a.username) = lower(r.username)) then
    return jsonb_build_object('status', 'username_taken');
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
end $function$;
