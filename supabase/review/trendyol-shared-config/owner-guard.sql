-- Integration-only sessions cannot grant general POS session privileges.
create table nohut_private.integration_owner_sessions(
 session_id uuid primary key,
 user_id uuid not null references nohut_private.app_users(user_id),
 device_id uuid not null references nohut_private.devices(device_id),
 expires_at timestamptz not null,
 revoked_at timestamptz
);
alter table nohut_private.integration_owner_sessions enable row level security;
revoke all on nohut_private.integration_owner_sessions from public,anon,authenticated,service_role;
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
 perform 1 from nohut_private.integration_owner_sessions s where s.session_id=p_session and s.user_id=p_user and s.device_id=p_device
 and s.revoked_at is null and s.expires_at>clock_timestamp() for share;
 if not found then return false; end if;
 perform 1 from auth.sessions s where s.id=p_session and s.user_id=p_user and (s.not_after is null or s.not_after>clock_timestamp()) for share;
 return found;
exception when insufficient_privilege then return false;
end $$;
revoke all on function nohut_private.shared_integration_owner_guard(text,uuid,uuid,uuid,uuid,bigint) from public,anon,authenticated,service_role;

-- Review-only RPC candidate: bind a fresh MFA session to an already
-- registered current-authority Windows device. No enrollment or rotation.
-- The real Auth gateway supplies auth.uid() and verified JWT claims.
-- No execute grant until separately approved deployment.
create function public.nohut_shared_integration_bind(p_device_id uuid,p_agent_token text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); sid uuid; a nohut_private.windows_agents%rowtype;
begin
 if u is null or public.nohut_jwt_claim('aal') is distinct from 'aal2'
 or public.nohut_jwt_claim('role') is distinct from 'authenticated'
 then raise exception 'denied' using errcode='42501'; end if;
 sid:=nullif(public.nohut_jwt_claim('session_id'),'')::uuid;
 if sid is null or p_device_id is null then raise exception 'denied' using errcode='42501'; end if;
 a:=nohut_private.authenticate_windows_agent(p_agent_token);
 if a.windows_device_id is distinct from p_device_id then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from nohut_private.app_users x where x.user_id=u and x.restaurant_id=a.restaurant_id and x.active and x.is_owner for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from nohut_private.devices x where x.device_id=p_device_id and x.user_id=u and x.client='windows' and x.revoked_at is null for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from auth.sessions x where x.id=sid and x.user_id=u and (x.not_after is null or x.not_after>clock_timestamp()) for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 insert into nohut_private.integration_owner_sessions(session_id,user_id,device_id,expires_at) values(sid,u,p_device_id,clock_timestamp()+interval '10 minutes') on conflict(session_id) do nothing;
 if not exists(select 1 from nohut_private.integration_owner_sessions x where x.session_id=sid and x.user_id=u and x.device_id=p_device_id and x.revoked_at is null and x.expires_at>clock_timestamp())
 then raise exception 'denied' using errcode='42501'; end if;
 return jsonb_build_object('status','ok','user_id',u,'session_id',sid,'device_id',p_device_id,'restaurant_id',a.restaurant_id,'aal','aal2','permission_version',(select permission_version from nohut_private.app_users where user_id=u));
end $$;
revoke all on function public.nohut_shared_integration_bind(uuid,text) from public,anon,authenticated,service_role;
