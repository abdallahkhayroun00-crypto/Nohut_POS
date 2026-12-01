-- REVIEW ONLY #111. Proposed offline recovery key (not a daily login factor).
-- Generate >=128 bits with a CSPRNG, display once to the verified owner,
-- and confirm saved before provisioning. The broker sends only a keyed
-- 64-hex digest bound to the account. No actual keys provisioned here.
create table nohut_private.owner_pin_recovery (
  user_id uuid primary key references nohut_private.app_users(user_id),
  verifier text not null,
  failed_count integer not null default 0 check(failed_count between 0 and 5),
  window_start timestamptz not null default clock_timestamp()
);
alter table nohut_private.owner_pin_recovery enable row level security;
alter table nohut_private.owner_pin_recovery force row level security;
do $$
begin
  execute format('create policy owner_pin_recovery_owner on nohut_private.owner_pin_recovery for all to %I using(true) with check(true)',current_user);
end $$;
revoke all on nohut_private.owner_pin_recovery from public,anon,authenticated,service_role;

-- Only trusted broker may call after verifying existing owner provider AAL2
-- and session. Existing PIN credential must already match. Cannot overwrite
-- a recovery key with knowledge of a five-digit PIN.
create function public.nohut_provision_owner_pin_recovery(
  p_owner_id uuid,p_session_id uuid,p_device_id uuid,p_pin_candidate text,p_recovery_candidate text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare v text;
begin
  if p_recovery_candidate is null or p_recovery_candidate !~ '^[0-9a-f]{64}$'
     or p_pin_candidate is null or p_pin_candidate !~ '^[0-9a-f]{64}$'
     or p_recovery_candidate=p_pin_candidate then return 'refused'; end if;
  perform 1 from nohut_private.app_users where user_id=p_owner_id and active and is_owner for update;
  if not found then return 'refused'; end if;
  if nohut_private.session_status(p_owner_id,p_session_id,p_device_id,'yonetici')<>'ok'
  then return 'refused'; end if;
  if exists(select 1 from nohut_private.owner_pin_recovery where user_id=p_owner_id)
  then return 'already_provisioned'; end if;
  if public.nohut_check_owner_pin_entry(p_owner_id,p_pin_candidate)<>'verified'
  then return 'refused'; end if;
  insert into nohut_private.owner_pin_recovery(user_id,verifier)
    values(p_owner_id,extensions.crypt(p_recovery_candidate,extensions.gen_salt('bf',10)));
  return 'provisioned';
end $$;

-- Rotate the recovery key and account PIN together, only after proof of
-- the existing high-entropy recovery key. Broker validates strong new PIN
-- and confirms replacement recovery key was saved before sending digests.
-- Separate durable recovery budget allows recovery even if PIN budget is
-- exhausted. No Windows authority or staff sessions modified. Invalidate
-- prior Yönetici sessions, PIN verifiers and unused enrollment tickets.
-- Provider revocation and direct-RLS review remain cutover dependencies.
create function public.nohut_recover_owner_pin_entry(
  p_owner_id uuid,p_recovery_candidate text,p_new_pin_candidate text,p_new_recovery_candidate text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  u nohut_private.app_users;
  r nohut_private.owner_pin_recovery;
  ts timestamptz;
begin
  if p_recovery_candidate is null or p_recovery_candidate !~ '^[0-9a-f]{64}$'
    or p_new_pin_candidate is null or p_new_pin_candidate !~ '^[0-9a-f]{64}$'
    or p_new_recovery_candidate is null or p_new_recovery_candidate !~ '^[0-9a-f]{64}$'
    or p_new_recovery_candidate in (p_recovery_candidate,p_new_pin_candidate)
    or p_new_pin_candidate=p_recovery_candidate then return 'refused'; end if;
  select * into u from nohut_private.app_users where user_id=p_owner_id and active and is_owner for update;
  if not found then return 'refused'; end if;
  select * into r from nohut_private.owner_pin_recovery where user_id=p_owner_id for update;
  if not found then return 'refused'; end if;
  ts:=clock_timestamp();
  if ts>=r.window_start+interval '15 minutes' then
    r.failed_count:=0; r.window_start:=ts;
  end if;
  if r.failed_count>=5 then return 'refused'; end if;
  if extensions.crypt(p_recovery_candidate,r.verifier) is distinct from r.verifier then
    update nohut_private.owner_pin_recovery set failed_count=r.failed_count+1,window_start=r.window_start where user_id=p_owner_id;
    return 'refused';
  end if;
  update nohut_private.owner_pin_entry_credentials set
    verifier=extensions.crypt(p_new_pin_candidate,extensions.gen_salt('bf',10)),provisioned_at=ts
    where user_id=p_owner_id;
  if not found then return 'refused'; end if;
  update nohut_private.owner_pin_recovery set
    verifier=extensions.crypt(p_new_recovery_candidate,extensions.gen_salt('bf',10)),failed_count=0,window_start=ts
    where user_id=p_owner_id;
  update nohut_private.owner_pin_enrollment_tickets set expires_at=least(expires_at,ts)
    where user_id=p_owner_id and consumed_at is null;
  update nohut_private.sessions s set revoked_at=ts
    where s.user_id=p_owner_id and s.revoked_at is null and exists(
      select 1 from nohut_private.devices d where d.device_id=s.device_id and d.client='yonetici');
  update nohut_private.devices set pin_verifier=null,pin_failed_count=0
    where user_id=p_owner_id and client='yonetici';
  delete from nohut_private.owner_pin_entry_budget where user_id=p_owner_id;
  insert into nohut_private.security_audit(restaurant_id,actor_user_id,action,detail)
    values(u.restaurant_id,p_owner_id,'owner_pin_entry.recovered','{}'::jsonb);
  return 'recovered';
end $$;
revoke all on function public.nohut_provision_owner_pin_recovery(uuid,uuid,uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.nohut_recover_owner_pin_entry(uuid,text,text,text) from public,anon,authenticated,service_role;
grant execute on function public.nohut_provision_owner_pin_recovery(uuid,uuid,uuid,text,text) to service_role;
grant execute on function public.nohut_recover_owner_pin_entry(uuid,text,text,text) to service_role;
