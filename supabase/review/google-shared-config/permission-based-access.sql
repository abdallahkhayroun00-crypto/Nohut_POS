-- REVIEW ONLY: owner decision 2026-11-30.
-- Google Business operations are permission-based across Windows and both apps.
-- No automatic role grants, credentials, provider cache or production changes.
update nohut_private.operation_catalogue
 set clients=array['windows','personel','yonetici']::text[]
 where operation_id in ('google.view','reviews.view','reviews.reply');
insert into nohut_private.operation_catalogue(operation_id,section,sensitivity,clients,default_roles)
values
 ('google.analytics','integrations','normal',array['windows','personel','yonetici'],array[]::text[]),
 ('google.profile.edit','integrations','elevated',array['windows','personel','yonetici'],array[]::text[])
on conflict(operation_id) do nothing;

-- Internal authorization boundary, called only after verified Auth JWT and
-- the relevant client's trusted-device/PIN session validation. Not an RPC.
-- No general integration-settings access and no credential management grant.
create function nohut_private.google_operation_guard(
 p_user uuid,p_session uuid,p_device uuid,p_client text,p_version bigint,p_action text)
returns uuid language plpgsql security invoker set search_path='' as $$
declare t uuid; op text;
begin
 op:=case p_action
 when 'profile_read' then 'google.view'
 when 'review_summary' then 'reviews.view'
 when 'review_page' then 'reviews.view'
 when 'review_reply' then 'reviews.reply'
 when 'analytics' then 'google.analytics'
 when 'profile_edit' then 'google.profile.edit'
 else null end;
 if op is null or p_client is null or p_client not in ('windows','personel','yonetici') then raise exception 'denied' using errcode='42501'; end if;
 select restaurant_id into t from nohut_private.app_users where user_id=p_user and active and permission_version=p_version for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from nohut_private.devices where device_id=p_device and user_id=p_user and client=p_client and revoked_at is null and pin_verifier is not null for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from nohut_private.sessions where session_id=p_session and user_id=p_user and device_id=p_device and revoked_at is null for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 perform 1 from auth.sessions where id=p_session and user_id=p_user and (not_after is null or not_after>clock_timestamp()) for share;
 if not found then raise exception 'denied' using errcode='42501'; end if;
 if nohut_private.authorize(p_user,p_session,p_device,p_client,op,p_version) is distinct from 'ok' then raise exception 'denied' using errcode='42501'; end if;
 return t;
end $$;
revoke all on function nohut_private.google_operation_guard(uuid,uuid,uuid,text,bigint,text) from public,anon,authenticated,service_role;
