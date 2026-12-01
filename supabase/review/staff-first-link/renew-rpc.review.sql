-- #105 REVIEW ONLY. Disposable CI RPC wrapper. No production migration.
-- Private implementation independently verifies fresh owner MFA, live agent,
-- exact checkpoint, active employee, matching grants and prior invite UUID.
begin;
create function public.nohut_renew_existing_staff_first_link(
  p_agent_token text,p_windows_device_id uuid,
  p_expected_seq bigint,p_expected_revision bigint,
  p_username text,p_pos_employee_id integer,p_role_template text,p_grants text[],
  p_expected_invite_id uuid,p_confirm boolean
) returns jsonb language sql security definer set search_path='' as $$
  select nohut_private.renew_existing_staff_first_link(
    p_agent_token,p_windows_device_id,p_expected_seq,p_expected_revision,
    p_username,p_pos_employee_id,p_role_template,p_grants,p_expected_invite_id,p_confirm)
$$;
revoke all on function public.nohut_renew_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[],uuid,boolean)
  from public,anon,authenticated,service_role;
grant execute on function public.nohut_renew_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[],uuid,boolean)
  to authenticated;
commit;
