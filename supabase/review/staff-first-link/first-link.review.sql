-- #105 REVIEW ONLY: private first-link candidate for disposable PostgreSQL CI.
-- No new public RPC, no production deployment, no change to legacy renewal.
begin;
create function nohut_private.issue_existing_staff_first_link(
  p_agent_token text, p_windows_device_id uuid,
  p_expected_seq bigint, p_expected_revision bigint,
  p_username text, p_pos_employee_id integer, p_role_template text,
  p_grants text[]
) returns jsonb
language plpgsql security invoker set search_path = '' as $$
declare
  actor nohut_private.app_users%rowtype;
  agent nohut_private.windows_agents%rowtype;
  uname text := lower(trim(coalesce(p_username, '')));
begin
  actor := nohut_private.require_owner(auth.uid(), public.nohut_jwt_claim('aal'));
  if p_windows_device_id is null or p_expected_seq is null or p_expected_seq < 0
     or p_expected_revision is null or p_expected_revision < 0
     or uname !~ '^[a-z0-9][a-z0-9._-]{2,31}$'
     or p_pos_employee_id is null or p_pos_employee_id <= 0
     or p_role_template is null or p_role_template not in ('Personel','Müdür','Yönetici','Muhasebe')
     or p_grants is null or array_position(p_grants, null) is not null then
    raise exception 'invalid_first_link' using errcode='22023';
  end if;
  -- Existing authentication locks the active authority epoch and agent row.
  agent := nohut_private.authenticate_windows_agent(p_agent_token);
  if agent.restaurant_id is distinct from actor.restaurant_id or
     agent.windows_device_id is distinct from p_windows_device_id then
    raise exception 'first_link_authority_mismatch' using errcode='42501';
  end if;
  -- Serialize first-link identity checks against inserts/updates by other
  -- identity writers, including the legacy invite RPC. Fail rather than wait
  -- on a competing transaction. Review lock scope before a public rollout.
  lock table nohut_private.app_users in share row exclusive mode nowait;
  lock table nohut_private.cloud_activation_invites in share row exclusive mode nowait;
  actor := nohut_private.require_owner(auth.uid(), public.nohut_jwt_claim('aal'));
  if actor.restaurant_id is distinct from agent.restaurant_id then
    raise exception 'first_link_authority_mismatch' using errcode='42501';
  end if;
  -- A fresh provider AAL2 session need not be registered as a persistent
  -- Nohut session. Verify proof inside this same transaction, under the
  -- authority and identity locks, without enrolling or rotating anything.
  if nohut_private.verify_staff_first_link_owner(p_agent_token,p_windows_device_id)
     is distinct from actor.restaurant_id then
    raise exception 'first_link_owner_session_required' using errcode='42501';
  end if;
  if not exists (
    select 1 from nohut_private.sync_checkpoints c
    where c.restaurant_id=agent.restaurant_id and c.authority_epoch=agent.authority_epoch
      and c.last_acked_seq=p_expected_seq and c.last_acked_revision=p_expected_revision
  ) then
    raise exception 'first_link_checkpoint_mismatch' using errcode='42501';
  end if;
  -- Existing synchronized employee identity only; never allocate a new row.
  perform 1 from nohut_private.employee_source_ids s
    join nohut_private.employees e using (restaurant_id,employee_id)
    where s.restaurant_id=agent.restaurant_id and s.local_id=p_pos_employee_id
      and e.active and e.deleted_at is null and e.source_revision<=p_expected_revision
    for share of s,e;
  if not found then
    raise exception 'first_link_employee_not_ready' using errcode='42501';
  end if;
  -- Username also guards the global activation resolver; return one generic
  -- refusal, no disclosure of another restaurant's identities.
  if exists(select 1 from nohut_private.app_users u
      where u.username=uname or
        (u.restaurant_id=actor.restaurant_id and u.pos_employee_id=p_pos_employee_id))
    or exists(select 1 from nohut_private.cloud_activation_invites i
      where i.username=uname or
        (i.restaurant_id=actor.restaurant_id and i.pos_employee_id=p_pos_employee_id)) then
    raise exception 'first_link_reconciliation_required' using errcode='23505';
  end if;
  -- Existing RPC validates explicit grants, generates a verifier-only code
  -- and audits issuance. The locks above ensure it cannot revoke an old invite
  -- as part of this first-link call. No automatic renewal or reset.
  return public.nohut_issue_cloud_activation_invite(
    uname,p_pos_employee_id,p_role_template,p_grants,72);
end $$;
revoke all on function nohut_private.issue_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[])
  from public,anon,authenticated,service_role;
commit;
