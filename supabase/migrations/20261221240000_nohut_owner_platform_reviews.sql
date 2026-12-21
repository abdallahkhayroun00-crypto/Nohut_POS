-- Geri Bildirimler (Trendyol GO reviews) in the cloud Yönetici (owner
-- 2026-12-21 "Also feedbacks of trendyol go?"). Nohut POS reports the same
-- review rows as its Geri Bildirimler page (no customer identity) as owner
-- projection kind 'platform_reviews', read with reviews.view.
-- Only widens the owner_projections kind list and the two projection RPCs.

alter table nohut_private.owner_projections drop constraint if exists owner_projections_kind_check;
alter table nohut_private.owner_projections add constraint owner_projections_kind_check
  check (kind in ('market_prices', 'google_profile', 'platform_reviews'));

create or replace function public.nohut_agent_report_owner_projection(p_token text, p_kind text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ag nohut_private.windows_agents;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  if p_kind not in ('market_prices', 'google_profile', 'platform_reviews') or p_payload is null
    or jsonb_typeof(p_payload) <> 'object' or octet_length(p_payload::text) > 1048576 then
    raise exception 'invalid_projection' using errcode = '22023';
  end if;
  if nohut_private.contains_forbidden_secret_key(p_payload) then
    raise exception 'credentials forbidden in projection' using errcode = '42501';
  end if;
  insert into nohut_private.owner_projections(restaurant_id, kind, payload, source_revision, updated_at)
  values (ag.restaurant_id, p_kind, p_payload,
          case when jsonb_typeof(p_payload->'sourceRevision') = 'number' then (p_payload->>'sourceRevision')::bigint end,
          clock_timestamp())
  on conflict (restaurant_id, kind) do update set
    payload = excluded.payload, source_revision = excluded.source_revision, updated_at = excluded.updated_at;
  return jsonb_build_object('status', 'ok');
end $$;
revoke all on function public.nohut_agent_report_owner_projection(text, text, jsonb) from public, authenticated, service_role;
grant execute on function public.nohut_agent_report_owner_projection(text, text, jsonb) to anon;

create or replace function public.nohut_owner_projection_view(
  p_device_id uuid, p_client text, p_permission_version bigint, p_kind text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  op text := case p_kind when 'market_prices' then 'dashboard.view' when 'google_profile' then 'google.view'
    when 'platform_reviews' then 'reviews.view' end;
  row nohut_private.owner_projections;
begin
  if uid is null or sid is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if op is null then return jsonb_build_object('status', 'invalid_kind'); end if;
  if nohut_private.authorize(uid, sid, p_device_id, p_client, op, p_permission_version) is distinct from 'ok' then
    return jsonb_build_object('status', 'forbidden');
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  select * into row from nohut_private.owner_projections p
   where p.restaurant_id = u.restaurant_id and p.kind = p_kind;
  if not found then return jsonb_build_object('status', 'empty'); end if;
  return jsonb_build_object('status', 'ok', 'payload', row.payload,
    'updatedAt', to_char(row.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'canReply', p_kind = 'google_profile'
      and nohut_private.authorize(uid, sid, p_device_id, p_client, 'reviews.reply', p_permission_version) = 'ok');
end $$;
revoke all on function public.nohut_owner_projection_view(uuid, text, bigint, text) from public, anon, service_role;
grant execute on function public.nohut_owner_projection_view(uuid, text, bigint, text) to authenticated;
