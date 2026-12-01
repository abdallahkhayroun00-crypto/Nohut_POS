-- #105 REVIEW ONLY. Fresh owner-scoped preview of the exact invite
-- generation to be replaced. No code, verifier or retry authorization.
begin;
create function public.nohut_preview_existing_staff_invite_renewal(
  p_agent_token text,p_windows_device_id uuid,p_username text,p_pos_employee_id integer,
  p_role_template text,p_grants text[]
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  rid uuid;
  uname text:=lower(trim(coalesce(p_username,'')));
  old_inv nohut_private.cloud_activation_invites%rowtype;
  exact_grants text[];
begin
  rid:=nohut_private.verify_staff_first_link_owner(p_agent_token,p_windows_device_id);
  if uname !~ '^[a-z0-9][a-z0-9._-]{2,31}$'
    or p_pos_employee_id is null or p_pos_employee_id<=0 or p_role_template is null
    or p_grants is null or array_position(p_grants,null) is not null then
    raise exception 'invalid_renewal_preview' using errcode='22023';
  end if;
  -- Same identity lock order as renewal; the subsequent confirmation must
  -- independently recheck every condition. Preview does not reserve anything.
  lock table nohut_private.app_users in share mode nowait;
  lock table nohut_private.cloud_activation_invites in share mode nowait;
  if nohut_private.verify_staff_first_link_owner(p_agent_token,p_windows_device_id) is distinct from rid
    or exists(select 1 from nohut_private.app_users u where u.username=uname
      or (u.restaurant_id=rid and u.pos_employee_id=p_pos_employee_id)) then
    raise exception 'renewal_reconciliation_required' using errcode='23505';
  end if;
  select * into old_inv from nohut_private.cloud_activation_invites i
    where i.restaurant_id=rid and i.username=uname and i.pos_employee_id=p_pos_employee_id
      and i.consumed_at is null and i.revoked_at is null;
  if not found or exists(select 1 from nohut_private.cloud_activation_invites i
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
  return jsonb_build_object('status','confirmation_required','restaurant_id',rid,
    'username',uname,'pos_employee_id',p_pos_employee_id,'expected_invite_id',old_inv.invite_id,
    'invite_state',case when old_inv.expires_at<=statement_timestamp() then 'expired'
      when old_inv.failed_attempts>=old_inv.max_attempts then 'locked' else 'pending' end,
    'retry_allowed',false);
end $$;
revoke all on function public.nohut_preview_existing_staff_invite_renewal(text,uuid,text,integer,text,text[])
  from public,anon,authenticated,service_role;
grant execute on function public.nohut_preview_existing_staff_invite_renewal(text,uuid,text,integer,text,text[]) to authenticated;
commit;
