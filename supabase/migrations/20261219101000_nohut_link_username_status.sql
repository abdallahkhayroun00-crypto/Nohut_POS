-- Owner ask 2026-12-19: check the username before asking for the PIN.
-- Public status only (no ids): member (with role), owner, inactive,
-- pending (waiting for approval) or new (would ask for approval).
create or replace function public.nohut_link_username_status(p_username text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  u text := lower(btrim(coalesce(p_username, '')));
  a nohut_private.app_users;
begin
  if u !~ '^[a-z0-9][a-z0-9._-]{2,31}$' then
    return jsonb_build_object('status', 'invalid');
  end if;
  select * into a from nohut_private.app_users where lower(username) = u limit 1;
  if found then
    if not a.active then return jsonb_build_object('status', 'inactive'); end if;
    if a.is_owner then return jsonb_build_object('status', 'owner'); end if;
    return jsonb_build_object('status', 'member', 'role', a.role_template);
  end if;
  if exists (select 1 from nohut_private.cloud_link_requests r
             where lower(r.username) = u and r.state = 'pending') then
    return jsonb_build_object('status', 'pending');
  end if;
  return jsonb_build_object('status', 'new');
end $$;

revoke all on function public.nohut_link_username_status(text) from public;
grant execute on function public.nohut_link_username_status(text) to anon, authenticated;
