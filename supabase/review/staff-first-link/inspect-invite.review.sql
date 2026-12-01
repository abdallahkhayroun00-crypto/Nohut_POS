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
  -- One MVCC snapshot. Revoked, unconsumed generations with the exact
  -- same identity are harmless history; conflicting aliases or consumed
  -- generations without a matching account are never hidden.
  with matched_users as (
    select u.username,u.pos_employee_id,u.is_owner,u.active
      from nohut_private.app_users u where u.restaurant_id=rid
        and (u.username=uname or u.pos_employee_id=p_pos_employee_id)
  ), matched_invites as (
    select i.username,i.pos_employee_id,i.consumed_at,i.revoked_at,
      i.expires_at,i.failed_attempts,i.max_attempts
      from nohut_private.cloud_activation_invites i where i.restaurant_id=rid
        and (i.username=uname or i.pos_employee_id=p_pos_employee_id)
  )
  select
    (select count(*) from matched_users),
    (select count(*) from matched_invites),
    (select case when u.is_owner then 'conflict' when u.active then 'account_active' else 'account_inactive' end
      from matched_users u where u.username=uname and u.pos_employee_id=p_pos_employee_id),
    case
      when exists(select 1 from matched_invites i where i.username<>uname or i.pos_employee_id<>p_pos_employee_id)
        or (select count(*) from matched_invites i where i.consumed_at is not null)>1
        or (select count(*) from matched_invites i where i.consumed_at is null and i.revoked_at is null)>1
        or (exists(select 1 from matched_invites i where i.consumed_at is not null)
          and exists(select 1 from matched_invites i where i.consumed_at is null and i.revoked_at is null))
        then 'conflict'
      when exists(select 1 from matched_invites i where i.consumed_at is not null) then 'consumed'
      when exists(select 1 from matched_invites i where i.consumed_at is null and i.revoked_at is null)
        then (select case when i.expires_at<=statement_timestamp() then 'expired'
          when i.failed_attempts>=i.max_attempts then 'locked' else 'pending' end
          from matched_invites i where i.consumed_at is null and i.revoked_at is null limit 1)
      when exists(select 1 from matched_invites) then 'revoked'
      else null
    end
  into n_users,n_invites,account_state,invite_state;
  result_state:=case
    when n_users>1 or (n_users=1 and account_state is null) then 'conflict'
    when account_state='conflict' or invite_state='conflict' then 'conflict'
    when n_users=1 and n_invites>0 and invite_state<>'consumed' then 'conflict'
    when n_users=1 then account_state
    when invite_state='consumed' then 'conflict'
    when n_invites>0 then invite_state
    else 'not_found'
  end;
  return jsonb_build_object('status',result_state,'restaurant_id',rid,
    'username',uname,'pos_employee_id',p_pos_employee_id,'retry_allowed',false);
end $$;
revoke all on function public.nohut_inspect_existing_staff_first_link(text,uuid,text,integer)
  from public,anon,authenticated,service_role;
grant execute on function public.nohut_inspect_existing_staff_first_link(text,uuid,text,integer) to authenticated;
commit;
