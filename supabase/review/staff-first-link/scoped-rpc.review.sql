-- #105 REVIEW ONLY: scoped Data API entry points for disposable CI.
-- Privileged wrappers are required to reach the private, RLS-protected
-- authority, identity and provider-session tables. No general login/session
-- registration. Every operation verifies JWT owner/AAL2 AND live provider
-- session AND scoped agent/device proof in the private implementation.
begin;
create function public.nohut_verify_existing_staff_first_link_owner(
  p_agent_token text,p_windows_device_id uuid
) returns jsonb language plpgsql security definer set search_path='' as $$
declare rid uuid;
begin
  rid:=nohut_private.verify_staff_first_link_owner(p_agent_token,p_windows_device_id);
  return jsonb_build_object('status','ok','aal','aal2',
    'device_id',p_windows_device_id,'restaurant_id',rid);
end $$;
create function public.nohut_issue_existing_staff_first_link(
  p_agent_token text,p_windows_device_id uuid,
  p_expected_seq bigint,p_expected_revision bigint,
  p_username text,p_pos_employee_id integer,p_role_template text,p_grants text[]
) returns jsonb language sql security definer set search_path='' as $$
  select nohut_private.issue_existing_staff_first_link(
    p_agent_token,p_windows_device_id,p_expected_seq,p_expected_revision,
    p_username,p_pos_employee_id,p_role_template,p_grants)
$$;
revoke all on function public.nohut_verify_existing_staff_first_link_owner(text,uuid)
  from public,anon,authenticated,service_role;
revoke all on function public.nohut_issue_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[])
  from public,anon,authenticated,service_role;
grant execute on function public.nohut_verify_existing_staff_first_link_owner(text,uuid) to authenticated;
grant execute on function public.nohut_issue_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[]) to authenticated;
commit;
