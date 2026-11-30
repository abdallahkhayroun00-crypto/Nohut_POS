-- REVIEW ONLY: current-authority Windows owner import authorization.
-- p_user and p_session are supplied ONLY by the server after a successful
-- authenticated nohut_windows_owner_session RPC, never from the request body.
-- No runtime grants, no deployment, no credential transfer.
create function nohut_private.shared_integration_owner_guard(
 p_token text,p_device uuid,p_user uuid,p_session uuid,p_restaurant uuid,p_permission_version bigint)
returns boolean language plpgsql security invoker set search_path='' as $$
declare a nohut_private.windows_agents%rowtype;
begin
 if p_device is null or p_user is null or p_session is null or p_restaurant is null or p_permission_version is null then return false; end if;
 a:=nohut_private.authenticate_windows_agent(p_token);
 if a.restaurant_id is distinct from p_restaurant or a.windows_device_id is distinct from p_device then return false; end if;
 -- Match current user, permission version, device and both session records.
 -- Locks last through the encrypted save transaction.
 perform 1 from nohut_private.app_users u where u.user_id=p_user and u.restaurant_id=p_restaurant
 and u.active and u.is_owner and u.permission_version=p_permission_version for share;
 if not found then return false; end if;
 perform 1 from nohut_private.devices d where d.device_id=p_device and d.user_id=p_user
 and d.client='windows' and d.revoked_at is null for share;
 if not found then return false; end if;
 perform 1 from nohut_private.sessions s where s.session_id=p_session and s.user_id=p_user and s.device_id=p_device
 and s.revoked_at is null for share;
 if not found then return false; end if;
 perform 1 from auth.sessions s where s.id=p_session and s.user_id=p_user and (s.not_after is null or s.not_after>clock_timestamp()) for share;
 return found;
exception when insufficient_privilege then return false;
end $$;
revoke all on function nohut_private.shared_integration_owner_guard(text,uuid,uuid,uuid,uuid,bigint) from public,anon,authenticated,service_role;
