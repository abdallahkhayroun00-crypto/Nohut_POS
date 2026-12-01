-- REVIEW ONLY #111. One-time authorization for a new device after the
-- account PIN check. No provider token is minted here, no AAL2 is asserted.
-- The broker must independently verify the provider user and session before
-- consuming the ticket. Not reachable from browser or native clients.
create table nohut_private.owner_pin_enrollment_tickets (
  ticket_id uuid primary key default gen_random_uuid(),
  user_id uuid not null references nohut_private.app_users(user_id),
  device_id uuid not null,
  expires_at timestamptz not null default (clock_timestamp()+interval '60 seconds'),
  consumed_at timestamptz,
  consumed_session_id uuid unique references nohut_private.sessions(session_id),
  check ((consumed_at is null) = (consumed_session_id is null))
);
alter table nohut_private.owner_pin_enrollment_tickets enable row level security;
alter table nohut_private.owner_pin_enrollment_tickets force row level security;
do $$
begin
  execute format('create policy owner_pin_enrollment_tickets_owner on nohut_private.owner_pin_enrollment_tickets for all to %I using(true) with check(true)',current_user);
end $$;
revoke all on nohut_private.owner_pin_enrollment_tickets from public,anon,authenticated,service_role;

create function public.nohut_begin_owner_pin_enrollment(
  p_owner_id uuid,p_device_id uuid,p_candidate text)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare t uuid;
begin
  if p_device_id is null then return null; end if;
  -- Serialize with account PIN recovery; lock owner before any ticket row.
  perform 1 from nohut_private.app_users where user_id=p_owner_id and active and is_owner for update;
  if not found then return null; end if;
  if public.nohut_check_owner_pin_entry(p_owner_id,p_candidate) <> 'verified'
  then return null; end if;
  -- Never allow a revoked, foreign, or differently scoped device to re-enroll.
  if exists (select 1 from nohut_private.devices where device_id=p_device_id
    and (user_id<>p_owner_id or client<>'yonetici' or revoked_at is not null))
  then return null; end if;
  insert into nohut_private.owner_pin_enrollment_tickets(user_id,device_id)
    values(p_owner_id,p_device_id) returning ticket_id into t;
  return t;
end $$;

-- Only after the broker has validated the genuine provider session and
-- confirmed its subject is the configured existing owner. This creates
-- application device/session records, NOT a provider session or MFA proof.
-- It cannot grant Windows authority or replace a provider AAL2 check.
create function public.nohut_finish_owner_pin_enrollment(
  p_ticket_id uuid,p_owner_id uuid,p_device_id uuid,p_session_id uuid,p_pin text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  t nohut_private.owner_pin_enrollment_tickets;
begin
  if p_session_id is null or p_pin is null or p_pin !~ '^[0-9]{5}$'
  then return 'refused'; end if;
  perform 1 from nohut_private.app_users where user_id=p_owner_id and active and is_owner for update;
  if not found then return 'refused'; end if;
  select * into t from nohut_private.owner_pin_enrollment_tickets
    where ticket_id=p_ticket_id for update;
  if not found or t.consumed_at is not null or t.expires_at<=clock_timestamp()
    or t.user_id is distinct from p_owner_id or t.device_id is distinct from p_device_id
  then return 'refused'; end if;
  -- Consumption and enrollment commit together; on a constraint failure the
  -- broker must discard the provider session and must not release any token.
  if exists(select 1 from nohut_private.sessions where session_id=p_session_id)
    or exists(select 1 from nohut_private.devices where device_id=p_device_id
      and (user_id<>p_owner_id or client<>'yonetici' or revoked_at is not null))
  then return 'refused'; end if;
  perform nohut_private.enroll_device(p_owner_id,p_device_id,p_session_id,'yonetici','PIN enrollment');
  perform nohut_private.set_pin(p_owner_id,p_device_id,p_session_id,p_pin);
  update nohut_private.owner_pin_enrollment_tickets
    set consumed_at=clock_timestamp(), consumed_session_id=p_session_id
    where ticket_id=p_ticket_id;
  return 'enrolled';
end $$;
revoke all on function public.nohut_begin_owner_pin_enrollment(uuid,uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.nohut_finish_owner_pin_enrollment(uuid,uuid,uuid,uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.nohut_begin_owner_pin_enrollment(uuid,uuid,text) to service_role;
grant execute on function public.nohut_finish_owner_pin_enrollment(uuid,uuid,uuid,uuid,text) to service_role;

-- Explicit provenance of a PIN-enrolled owner session. Distinct from MFA.
-- The provider JWT subject/session, live application session, active owner,
-- exact device and consumed ticket must all agree. No client-supplied user
-- or session id; cannot be used to enroll another device or elevate to AAL2.
create function public.nohut_owner_pin_session_status(p_device_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := public.nohut_jwt_claim('session_id')::uuid;
begin
  if uid is null or sid is null or p_device_id is null
     or public.nohut_jwt_claim('aal') is distinct from 'aal1'
  then return 'refused'; end if;
  if nohut_private.session_status(uid,sid,p_device_id,'yonetici') <> 'ok'
  then return 'refused'; end if;
  if not exists (
    select 1 from nohut_private.owner_pin_enrollment_tickets t
    join nohut_private.app_users u on u.user_id=t.user_id
    join nohut_private.devices d on d.device_id=t.device_id and d.user_id=t.user_id
    where t.user_id=uid and t.device_id=p_device_id and t.consumed_session_id=sid
      and t.consumed_at is not null and u.active and u.is_owner
      and d.client='yonetici' and d.revoked_at is null and d.pin_verifier is not null
  ) then return 'refused'; end if;
  return 'pin_session';
end $$;
revoke all on function public.nohut_owner_pin_session_status(uuid) from public,anon,authenticated,service_role;
grant execute on function public.nohut_owner_pin_session_status(uuid) to authenticated;
