-- #105 REVIEW ONLY. Explicit replacement of a known unconsumed invite.
-- No public renewal endpoint yet. The caller must obtain the exact current
-- invite ID via a separately reviewed owner-only preview, then confirm.
begin;
create function nohut_private.renew_existing_staff_first_link(
  p_agent_token text,p_windows_device_id uuid,
  p_expected_seq bigint,p_expected_revision bigint,
  p_username text,p_pos_employee_id integer,p_role_template text,p_grants text[],
  p_expected_invite_id uuid,p_confirm boolean
) returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  rid uuid;
  agent nohut_private.windows_agents%rowtype;
  old_inv nohut_private.cloud_activation_invites%rowtype;
  uname text:=lower(trim(coalesce(p_username,'')));
  exact_grants text[];
  receipt jsonb;
begin
  if p_confirm is distinct from true or p_expected_invite_id is null
    or p_expected_seq is null or p_expected_seq<0
    or p_expected_revision is null or p_expected_revision<0
    or uname !~ '^[a-z0-9][a-z0-9._-]{2,31}$'
    or p_pos_employee_id is null or p_pos_employee_id<=0
    or p_role_template is null or p_grants is null
    or array_position(p_grants,null) is not null then
    raise exception 'invalid_renewal_confirmation' using errcode='22023';
  end if;
  perform nohut_private.require_owner(auth.uid(),public.nohut_jwt_claim('aal'));
  agent:=nohut_private.authenticate_windows_agent(p_agent_token);
  lock table nohut_private.app_users in share row exclusive mode nowait;
  lock table nohut_private.cloud_activation_invites in share row exclusive mode nowait;
  rid:=nohut_private.verify_staff_first_link_owner(p_agent_token,p_windows_device_id);
  if rid is distinct from agent.restaurant_id or not exists(
    select 1 from nohut_private.sync_checkpoints c
      where c.restaurant_id=rid and c.authority_epoch=agent.authority_epoch
      and c.last_acked_seq=p_expected_seq and c.last_acked_revision=p_expected_revision
  ) then raise exception 'renewal_checkpoint_mismatch' using errcode='42501'; end if;
  perform 1 from nohut_private.employee_source_ids s
    join nohut_private.employees e using(restaurant_id,employee_id)
    where s.restaurant_id=rid and s.local_id=p_pos_employee_id and e.active
      and e.deleted_at is null and e.source_revision<=p_expected_revision for share of s,e;
  if not found then raise exception 'renewal_employee_not_ready' using errcode='42501'; end if;

  -- Exact compare-and-swap. A stale confirmation or retransmission cannot
  -- replace the next generation. No reset of an existing cloud account.
  if exists(select 1 from nohut_private.app_users u where u.username=uname
    or (u.restaurant_id=rid and u.pos_employee_id=p_pos_employee_id)) then
    raise exception 'renewal_reconciliation_required' using errcode='23505';
  end if;
  select * into old_inv from nohut_private.cloud_activation_invites i
    where i.invite_id=p_expected_invite_id and i.restaurant_id=rid
      and i.username=uname and i.pos_employee_id=p_pos_employee_id
      and i.consumed_at is null and i.revoked_at is null for update;
  if not found then raise exception 'renewal_reconciliation_required' using errcode='23505'; end if;
  if exists(select 1 from nohut_private.cloud_activation_invites i
    where (i.username=uname or (i.restaurant_id=rid and i.pos_employee_id=p_pos_employee_id))
      and i.invite_id<>old_inv.invite_id
      and (i.restaurant_id<>rid or i.username<>uname or i.pos_employee_id<>p_pos_employee_id
        or i.consumed_at is not null or i.revoked_at is null)) then
    raise exception 'renewal_reconciliation_required' using errcode='23505';
  end if;
  select coalesce(array_agg(distinct g order by g),'{}'::text[]) into exact_grants from unnest(p_grants) g;
  if old_inv.role_template is distinct from p_role_template or old_inv.grants is distinct from exact_grants then
    raise exception 'renewal_permissions_changed' using errcode='42501';
  end if;
  -- Existing issuer validates grants, revokes only the matching unconsumed
  -- invitation under the above locks, and creates a bcrypt-only replacement.
  -- Its attempt-throttle history remains untouched.
  receipt:=public.nohut_issue_cloud_activation_invite(uname,p_pos_employee_id,p_role_template,exact_grants,72);
  if receipt->>'code' is null or extensions.crypt(receipt->>'code',old_inv.code_verifier)=old_inv.code_verifier then
    raise exception 'renewal_code_collision' using errcode='P0001';
  end if;
  insert into nohut_private.security_audit(restaurant_id,actor_user_id,action,detail)
    values(rid,auth.uid(),'cloud_invite.renewed',jsonb_build_object(
      'previous_invite_id',old_inv.invite_id,'invite_id',receipt->>'invite_id',
      'pos_employee_id',p_pos_employee_id,'username',uname));
  return receipt;
end $$;
revoke all on function nohut_private.renew_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[],uuid,boolean)
  from public,anon,authenticated,service_role;
commit;
