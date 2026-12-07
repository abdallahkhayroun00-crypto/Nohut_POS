-- Real-time reconciliation signal for the Yönetici/Personel apps (owner request
-- 2026-12-06). One cheap, authorized read that returns only per-topic change
-- markers: no business data, no amounts, no names. Clients poll it every few
-- seconds while visible (and on resume/online); when a marker changes they
-- refetch just the affected projection through the normal permission-checked
-- RPCs. A push transport (Realtime) can later only ACCELERATE this; correctness
-- never depends on it.
begin;

create function public.nohut_sync_watermark(p_device_id uuid, p_client text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  verdict text;
  rid uuid;
  cp record;
  marks jsonb;
begin
  if uid is null or sid is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if p_client not in ('yonetici', 'personel') then return jsonb_build_object('status', 'client_not_allowed'); end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if not found then return jsonb_build_object('status', 'unknown_user'); end if;
  -- Any signed-in person who may see tables (staff) or the dashboard (owner/manager).
  verdict := nohut_private.authorize(uid, sid, p_device_id, p_client,
    case p_client when 'yonetici' then 'dashboard.view' else 'tables.view' end, u.permission_version);
  if verdict <> 'ok' then return jsonb_build_object('status', verdict); end if;
  rid := u.restaurant_id;

  select c.last_acked_seq, c.last_acked_revision, c.updated_at into cp
    from nohut_private.sync_checkpoints c
    join nohut_private.authority_epochs e on e.restaurant_id = c.restaurant_id and e.authority_epoch = c.authority_epoch
   where c.restaurant_id = rid and e.retired_at is null
   order by c.updated_at desc limit 1;

  marks := jsonb_build_object(
    -- Every typed fact (orders, payments, finance, catalog, staff) advances this.
    'ledger', coalesce(cp.last_acked_seq, 0)::text || ':' || coalesce(cp.last_acked_revision, 0)::text,
    'sales', coalesce((select max(source_revision)::text || ':' || max(business_day)::text
                         from nohut_private.sales_analytics_snapshots where restaurant_id = rid), '0'),
    'performance', coalesce((select max(source_revision)::text from nohut_private.performance_snapshots where restaurant_id = rid), '0'),
    'finance', coalesce((select max(source_revision)::text from nohut_private.finance_month_snapshots where restaurant_id = rid), '0'),
    'platforms', coalesce((select max(extract(epoch from updated_at))::bigint::text
                             from nohut_private.platform_provider_state where restaurant_id = rid), '0'),
    -- Commands move through pending → confirmed; the count + newest issue time changes on every transition.
    'commands', (select count(*) filter (where state in ('pending', 'processing'))::text || ':' ||
                        count(*) filter (where state not in ('pending', 'processing'))::text || ':' ||
                        coalesce(max(extract(epoch from issued_at))::bigint::text, '0')
                   from nohut_private.commands where restaurant_id = rid));

  return jsonb_build_object('status', 'ok', 'marks', marks,
    'lastSyncAt', case when cp.updated_at is null then null
                       else to_char(cp.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') end,
    'serverTime', to_char(clock_timestamp() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
end $$;
revoke all on function public.nohut_sync_watermark(uuid, text) from public, anon, authenticated, service_role;
grant execute on function public.nohut_sync_watermark(uuid, text) to authenticated;

commit;
