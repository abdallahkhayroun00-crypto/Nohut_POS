-- #105 REVIEW ONLY. Fresh provider session proof for a single staff first-link.
-- Called by a private privileged server operation, never as a public login RPC.
-- Does not enroll a device, register a Nohut session, rotate an agent or issue a code.
begin;
create function nohut_private.verify_staff_first_link_owner(
  p_agent_token text, p_windows_device_id uuid
) returns uuid
language plpgsql security invoker set search_path = '' as $$
declare
  actor nohut_private.app_users%rowtype;
  agent nohut_private.windows_agents%rowtype;
  sid uuid;
begin
  actor := nohut_private.require_owner(auth.uid(), public.nohut_jwt_claim('aal'));
  sid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  if sid is null or p_windows_device_id is null then
    raise exception 'first_link_owner_session_required' using errcode='42501';
  end if;
  -- Existing token validation locks the live authority epoch and agent.
  agent := nohut_private.authenticate_windows_agent(p_agent_token);
  if agent.restaurant_id is distinct from actor.restaurant_id or
     agent.windows_device_id is distinct from p_windows_device_id then
    raise exception 'first_link_authority_mismatch' using errcode='42501';
  end if;
  -- No registration or revival of revoked devices.
  perform 1 from nohut_private.devices d
    where d.device_id=p_windows_device_id and d.user_id=actor.user_id
      and d.client='windows' and d.revoked_at is null for share;
  if not found then
    raise exception 'first_link_owner_session_required' using errcode='42501';
  end if;
  -- A fresh GoTrue login generates a new session ID. It is not required
  -- to already have a Nohut session, but an existing mismatched/revoked
  -- Nohut session cannot be revived by this proof.
  if exists(select 1 from nohut_private.sessions s where s.session_id=sid
    and (s.user_id is distinct from actor.user_id
      or s.device_id is distinct from p_windows_device_id or s.revoked_at is not null)) then
    raise exception 'first_link_owner_session_required' using errcode='42501';
  end if;
  -- Signed AAL2 claim AND corresponding live provider session. Deliberately
  -- short freshness window for this sensitive one-shot operation; not a
  -- general-purpose owner login or ongoing authority.
  if not exists(select 1 from auth.sessions s
    where s.id=sid and s.user_id=actor.user_id and s.aal::text='aal2'
      and s.created_at between clock_timestamp()-interval '5 minutes' and clock_timestamp()
      and (s.not_after is null or s.not_after>clock_timestamp())) then
    raise exception 'first_link_owner_session_required' using errcode='42501';
  end if;
  -- Recheck the owner after taking the existing authority/device locks.
  actor := nohut_private.require_owner(auth.uid(), public.nohut_jwt_claim('aal'));
  if actor.restaurant_id is distinct from agent.restaurant_id then
    raise exception 'first_link_authority_mismatch' using errcode='42501';
  end if;
  return actor.restaurant_id;
end $$;
revoke all on function nohut_private.verify_staff_first_link_owner(text,uuid)
  from public,anon,authenticated,service_role;
commit;
