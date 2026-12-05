-- Finans month projection for the Yönetici app (full-cloud requirement).
-- The Windows authority computes the month view (same function as the LAN
-- `monthView`), the agent reports it, clients read it behind `finance.view`.
-- Same trust model as sales analytics: private table, FORCE RLS, no client
-- grants, monotonic source revision, credential keys rejected, size bounded.
begin;

create table nohut_private.finance_month_snapshots (
  restaurant_id uuid not null references nohut_private.restaurants,
  month_key text not null check (month_key ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  view jsonb not null check (jsonb_typeof(view) = 'object'),
  calculated_at timestamptz not null,
  source_revision bigint not null check (source_revision > 0),
  updated_at timestamptz not null default now(),
  primary key (restaurant_id, month_key)
);
alter table nohut_private.finance_month_snapshots enable row level security;
alter table nohut_private.finance_month_snapshots force row level security;
do $$
begin
  execute format('create policy finance_month_snapshots_owner on nohut_private.finance_month_snapshots for all to %I using(true) with check(true)', current_user);
end $$;
revoke all on table nohut_private.finance_month_snapshots from public, anon, authenticated, service_role;

create function public.nohut_agent_report_finance_month(p_token text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ag nohut_private.windows_agents;
  v_month text;
  v_rev bigint;
  v_calc timestamptz;
  v_existing bigint;
  v_now timestamptz := clock_timestamp();
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' or jsonb_typeof(p_payload->'view') <> 'object' then
    raise exception 'invalid_finance_month_payload' using errcode = '22023';
  end if;
  if nohut_private.contains_forbidden_secret_key(p_payload) then
    raise exception 'credentials_forbidden_in_finance' using errcode = '42501';
  end if;
  if pg_column_size(p_payload) > 2000000 then
    raise exception 'finance_month_too_large' using errcode = '22023';
  end if;
  v_month := p_payload->>'month';
  if v_month is null or v_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' or p_payload->'view'->>'month' is distinct from v_month then
    raise exception 'invalid_finance_month' using errcode = '22023';
  end if;
  begin
    v_rev := (p_payload->>'sourceRevision')::bigint;
    v_calc := coalesce((p_payload->>'calculatedAt')::timestamptz, v_now);
  exception when others then
    raise exception 'invalid_finance_revision' using errcode = '22023';
  end;
  if v_rev is null or v_rev <= 0 then raise exception 'invalid_finance_revision' using errcode = '22023'; end if;

  select source_revision into v_existing from nohut_private.finance_month_snapshots
   where restaurant_id = ag.restaurant_id and month_key = v_month;
  if v_existing is not null and v_rev < v_existing then
    return jsonb_build_object('status', 'stale_ignored', 'month', v_month, 'currentRevision', v_existing);
  end if;

  insert into nohut_private.finance_month_snapshots(restaurant_id, month_key, view, calculated_at, source_revision, updated_at)
  values (ag.restaurant_id, v_month, p_payload->'view', v_calc, v_rev, v_now)
  on conflict (restaurant_id, month_key) do update set
    view = excluded.view, calculated_at = excluded.calculated_at,
    source_revision = excluded.source_revision, updated_at = v_now;
  return jsonb_build_object('status', 'ok', 'month', v_month, 'sourceRevision', v_rev);
end $$;
revoke all on function public.nohut_agent_report_finance_month(text, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.nohut_agent_report_finance_month(text, jsonb) to anon, authenticated;

create function public.nohut_finance_month_view(p_device_id uuid, p_client text, p_permission_version bigint, p_month text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  auth_code text;
  u nohut_private.app_users;
  snap nohut_private.finance_month_snapshots;
begin
  if uid is null or sid is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if p_month is null or p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' then
    return jsonb_build_object('status', 'invalid_month');
  end if;
  auth_code := nohut_private.authorize(uid, sid, p_device_id, p_client, 'finance.view', p_permission_version);
  if auth_code <> 'ok' then return jsonb_build_object('status', 'forbidden', 'code', auth_code); end if;
  select * into u from nohut_private.app_users where user_id = uid;
  select * into snap from nohut_private.finance_month_snapshots
   where restaurant_id = u.restaurant_id and month_key = p_month;
  if snap.restaurant_id is null then
    return jsonb_build_object('status', 'ok', 'view', null, 'syncMeta', jsonb_build_object('month', p_month, 'hasData', false));
  end if;
  return jsonb_build_object('status', 'ok', 'view', snap.view,
    'syncMeta', jsonb_build_object('month', p_month, 'hasData', true, 'sourceRevision', snap.source_revision,
      'updatedAt', to_char(snap.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')));
end $$;
revoke all on function public.nohut_finance_month_view(uuid, text, bigint, text) from public, anon, service_role;
grant execute on function public.nohut_finance_month_view(uuid, text, bigint, text) to authenticated;

commit;
