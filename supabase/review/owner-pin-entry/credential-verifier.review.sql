-- REVIEW ONLY #111: account-level PIN verifier, not a session issuer.
-- The trusted broker computes a 64-hex HMAC-SHA256 using a secret pepper
-- held outside the DB and binds it to the configured owner UUID. Never pass
-- the pepper or raw PIN into the new-device check. Store only a bcrypt
-- verifier of the HMAC, not the HMAC itself.
create table nohut_private.owner_pin_entry_credentials (
  user_id uuid primary key references nohut_private.app_users(user_id),
  verifier text not null,
  provisioned_at timestamptz not null default now()
);
alter table nohut_private.owner_pin_entry_credentials enable row level security;
alter table nohut_private.owner_pin_entry_credentials force row level security;
do $$
begin
  execute format('create policy owner_pin_entry_credentials_owner on nohut_private.owner_pin_entry_credentials for all to %I using (true) with check (true)', current_user);
end $$;
revoke all on nohut_private.owner_pin_entry_credentials from public, anon, authenticated, service_role;

-- One-time migration, only through the server broker, from a currently
-- authenticated legacy owner session (the broker must verify the provider
-- JWT, aal2, and device identity before calling). Also verify the actual
-- existing device PIN here. Never choose a new PIN for the owner.
-- Existing credential cannot be overwritten by this operation.
create function public.nohut_provision_owner_pin_entry(
  p_owner_id uuid, p_session_id uuid, p_device_id uuid,
  p_existing_pin text, p_candidate text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  u nohut_private.app_users;
  verdict text;
begin
  if p_existing_pin is null or p_existing_pin !~ '^[0-9]{5}$'
     or p_candidate is null or p_candidate !~ '^[0-9a-f]{64}$' then return 'refused'; end if;
  select * into u from nohut_private.app_users
    where user_id = p_owner_id and active and is_owner for update;
  if not found then return 'refused'; end if;
  if nohut_private.session_status(p_owner_id,p_session_id,p_device_id,'yonetici') <> 'ok'
    then return 'refused'; end if;
  if exists (select 1 from nohut_private.owner_pin_entry_credentials where user_id=p_owner_id)
    then return 'already_provisioned'; end if;
  verdict := nohut_private.verify_pin(p_owner_id,p_device_id,p_existing_pin);
  if verdict <> 'ok' then return 'refused'; end if;
  insert into nohut_private.owner_pin_entry_credentials(user_id,verifier)
    values (p_owner_id,extensions.crypt(p_candidate,extensions.gen_salt('bf',10)));
  insert into nohut_private.security_audit(restaurant_id,actor_user_id,action,detail)
    values (u.restaurant_id,p_owner_id,'owner_pin_entry.provisioned',jsonb_build_object('device',p_device_id));
  return 'provisioned';
end $$;

-- Reserve and verify in the SAME committed RPC. Every attempt, including a
-- correct one, consumes a durable slot; a failure must return, not raise.
-- A verified result is NOT a Supabase session, not an aal2 assertion, and
-- cannot be used directly by a client. Session issuance remains separate.
create function public.nohut_check_owner_pin_entry(p_owner_id uuid,p_candidate text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  v text;
begin
  if p_candidate is null or p_candidate !~ '^[0-9a-f]{64}$' then return 'refused'; end if;
  if not public.nohut_reserve_owner_pin_entry(p_owner_id) then return 'refused'; end if;
  select c.verifier into v from nohut_private.owner_pin_entry_credentials c
    join nohut_private.app_users u using(user_id)
    where c.user_id=p_owner_id and u.active and u.is_owner;
  if v is null or extensions.crypt(p_candidate,v) is distinct from v then return 'refused'; end if;
  return 'verified';
end $$;
revoke all on function public.nohut_provision_owner_pin_entry(uuid,uuid,uuid,text,text) from public, anon, authenticated, service_role;
revoke all on function public.nohut_check_owner_pin_entry(uuid,text) from public, anon, authenticated, service_role;
grant execute on function public.nohut_provision_owner_pin_entry(uuid,uuid,uuid,text,text) to service_role;
grant execute on function public.nohut_check_owner_pin_entry(uuid,text) to service_role;
