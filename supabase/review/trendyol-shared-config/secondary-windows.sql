-- REVIEW ONLY. Secondary Windows integration access is independent of the
-- cashier authority epoch. It never enrolls a Windows agent or grants POS writes.
-- The secondary generates a random 32-byte token locally, stores it in DPAPI,
-- and shows its SHA-256 fingerprint to the owner for explicit approval.
create table nohut_private.integration_secondary_devices(
 device_id uuid primary key references nohut_private.devices(device_id),
 restaurant_id uuid not null references nohut_private.restaurants(restaurant_id),
 user_id uuid not null references nohut_private.app_users(user_id),
 token_sha256 bytea not null unique check(octet_length(token_sha256)=32),
 approved_at timestamptz not null default clock_timestamp(),
 revoked_at timestamptz
);
create table nohut_private.integration_secondary_sessions(
 session_id uuid primary key,
 device_id uuid not null references nohut_private.integration_secondary_devices(device_id),
 user_id uuid not null,
 expires_at timestamptz not null,
 revoked_at timestamptz
);
alter table nohut_private.integration_secondary_devices enable row level security;
alter table nohut_private.integration_secondary_sessions enable row level security;
revoke all on nohut_private.integration_secondary_devices,nohut_private.integration_secondary_sessions from public,anon,authenticated,service_role;

-- Existing authorized primary must approve a separately registered native
-- Windows device. Never accept a phone/yonetici device or change authority.
create function public.nohut_shared_secondary_approve(p_primary_device uuid,p_agent_token text,p_secondary_device uuid,p_fingerprint text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare s jsonb; u uuid:=auth.uid(); t uuid; changed integer;
begin
 if p_secondary_device is null or p_secondary_device=p_primary_device or p_fingerprint is null or p_fingerprint !~ '^[0-9a-f]{64}$' then raise exception 'denied' using errcode='42501'; end if;
 s:=public.nohut_shared_integration_bind(p_primary_device,p_agent_token);
 t:=(s->>'restaurant_id')::uuid;
 if not nohut_private.shared_integration_owner_guard(p_agent_token,p_primary_device,u,(s->>'session_id')::uuid,t,(s->>'permission_version')::bigint) then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from nohut_private.devices d where d.device_id=p_secondary_device and d.user_id=u and d.client='windows' and d.revoked_at is null for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 insert into nohut_private.integration_secondary_devices(device_id,restaurant_id,user_id,token_sha256) values(p_secondary_device,t,u,decode(p_fingerprint,'hex')) on conflict(device_id) do nothing;
 get diagnostics changed=row_count;
 return jsonb_build_object('status',case when changed=1 then 'ok' else 'already_registered' end);
end $$;
revoke all on function public.nohut_shared_secondary_approve(uuid,text,uuid,text) from public,anon,authenticated,service_role;

create function public.nohut_shared_secondary_bind(p_device_id uuid,p_device_token text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); sid uuid; d nohut_private.integration_secondary_devices%rowtype; v bigint;
begin
 if u is null or public.nohut_jwt_claim('aal') is distinct from 'aal2' or public.nohut_jwt_claim('role') is distinct from 'authenticated' or p_device_token is null or p_device_token !~ '^[0-9a-f]{64}$' then raise exception 'denied' using errcode='42501'; end if;
 sid:=nullif(public.nohut_jwt_claim('session_id'),'')::uuid;
 select * into d from nohut_private.integration_secondary_devices x where x.device_id=p_device_id and x.user_id=u and x.revoked_at is null and x.token_sha256=sha256(convert_to(p_device_token,'UTF8')) for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 select permission_version into v from nohut_private.app_users x where x.user_id=u and x.restaurant_id=d.restaurant_id and x.active and x.is_owner for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from nohut_private.devices x where x.device_id=p_device_id and x.user_id=u and x.client='windows' and x.revoked_at is null for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from auth.sessions x where x.id=sid and x.user_id=u and (x.not_after is null or x.not_after>clock_timestamp()) for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 insert into nohut_private.integration_secondary_sessions(session_id,device_id,user_id,expires_at) values(sid,p_device_id,u,clock_timestamp()+interval '10 minutes') on conflict(session_id) do nothing;
 if not exists(select 1 from nohut_private.integration_secondary_sessions x where x.session_id=sid and x.device_id=p_device_id and x.user_id=u and x.revoked_at is null and x.expires_at>clock_timestamp()) then raise exception 'denied' using errcode='42501'; end if;
 return jsonb_build_object('status','ok','user_id',u,'session_id',sid,'device_id',p_device_id,'restaurant_id',d.restaurant_id,'permission_version',v,'aal','aal2');
end $$;
revoke all on function public.nohut_shared_secondary_bind(uuid,text) from public,anon,authenticated,service_role;

-- Secondary storage capability is READ ONLY, no save, no credential export.
-- Only server runtime can receive encrypted envelopes for on-demand verification.
create function nohut_private.integration_secondary_read(p_token text,p_device uuid,p_user uuid,p_session uuid,p_restaurant uuid,p_version bigint,p_provider text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
 if p_token is null or p_token !~ '^[0-9a-f]{64}$' or p_provider is null or p_provider not in ('google-business','trendyol') then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from nohut_private.integration_secondary_devices x where x.device_id=p_device and x.user_id=p_user and x.restaurant_id=p_restaurant and x.revoked_at is null and x.token_sha256=sha256(convert_to(p_token,'UTF8')) for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from nohut_private.app_users x where x.user_id=p_user and x.restaurant_id=p_restaurant and x.is_owner and x.active and x.permission_version=p_version for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from nohut_private.devices x where x.device_id=p_device and x.user_id=p_user and x.client='windows' and x.revoked_at is null for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from nohut_private.integration_secondary_sessions x where x.session_id=p_session and x.device_id=p_device and x.user_id=p_user and x.revoked_at is null and x.expires_at>clock_timestamp() for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from auth.sessions x where x.id=p_session and x.user_id=p_user and (x.not_after is null or x.not_after>clock_timestamp()) for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 if p_provider='trendyol' then
 select jsonb_build_object('revision',x.revision,'iv',x.iv,'ciphertext',x.ciphertext) into result from nohut_private.trendyol_shared_config x where x.restaurant_id=p_restaurant;
 else
 select jsonb_build_object('revision',x.revision,'iv',x.iv,'ciphertext',x.ciphertext) into result from nohut_private.google_shared_config x where x.restaurant_id=p_restaurant;
 end if;
 return result;
end $$;
revoke all on function nohut_private.integration_secondary_read(text,uuid,uuid,uuid,uuid,bigint,text) from public,anon,authenticated,service_role;
grant execute on function nohut_private.integration_secondary_read(text,uuid,uuid,uuid,uuid,bigint,text) to nohut_integration_runtime;
