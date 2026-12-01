-- #105 REVIEW ONLY. Inspect invitation state without recovering a plaintext
-- code, clearing a local reservation, issuing, revoking or resetting anything.
begin;
create function public.nohut_inspect_existing_staff_first_link(
  p_agent_token text,p_windows_device_id uuid,p_username text,p_pos_employee_id integer
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  rid uuid;
  uname text:=lower(trim(coalesce(p_username,'')));
  n_users bigint; n_invites bigint;
  account_state text; invite_state text; result_state text;
begin
  rid:=nohut_private.verify_staff_first_link_owner(p_agent_token,p_windows_device_id);
  if uname !~ '^[a-z0-9][a-z0-9._-]{2,31}$'
    or p_pos_employee_id is null or p_pos_employee_id<=0 then
    raise exception 'invalid_first_link' using errcode='22023';
  end if;
  -- One MVCC statement for both identity sources; the result is a snapshot,
  -- never authorization to retry an uncertain dispatch. No cross-tenant
  -- account, invite identifier, verifier, code or grants are returned.
  select
    (select count(*) from nohut_private.app_users u where u.restaurant_id=rid
       and (u.username=uname or u.pos_employee_id=p_pos_employee_id)),
    (select count(*) from nohut_private.cloud_activation_invites i where i.restaurant_id=rid
       and (i.username=uname or i.pos_employee_id=p_pos_employee_id)),
    (select case when u.is_owner then 'conflict' when u.active then 'account_active' else 'account_inactive' end
       from nohut_private.app_users u where u.restaurant_id=rid and u.username=uname
         and u.pos_employee_id=p_pos_employee_id),
    (select case when i.consumed_at is not null then 'consumed'
      when i.revoked_at is not null then 'revoked'
      when i.expires_at<=statement_timestamp() then 'expired'
      when i.failed_attempts>=i.max_attempts then 'locked'
      else 'pending' end
       from nohut_private.cloud_activation_invites i where i.restaurant_id=rid
         and i.username=uname and i.pos_employee_id=p_pos_employee_id
       order by i.created_at desc,i.invite_id limit 1)
  into n_users,n_invites,account_state,invite_state;
  result_state:=case
    when n_users>1 or n_invites>1 then 'conflict'
    when n_users=1 and account_state is null then 'conflict'
    when n_invites=1 and invite_state is null then 'conflict'
    when account_state='conflict' then 'conflict'
    when n_users=1 and n_invites=1 and invite_state<>'consumed' then 'conflict'
    when n_users=1 then account_state
    when invite_state='consumed' then 'conflict'
    when n_invites=1 then invite_state
    else 'not_found'
  end;
  return jsonb_build_object('status',result_state,'restaurant_id',rid,
    'username',uname,'pos_employee_id',p_pos_employee_id,'retry_allowed',false);
end $$;
revoke all on function public.nohut_inspect_existing_staff_first_link(text,uuid,text,integer)
  from public,anon,authenticated,service_role;
grant execute on function public.nohut_inspect_existing_staff_first_link(text,uuid,text,integer) to authenticated;
commit;
