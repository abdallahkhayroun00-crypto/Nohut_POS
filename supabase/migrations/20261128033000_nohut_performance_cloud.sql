-- Increment G (Phase 6 — Personal & Team Performance Cloud Projections):
-- Windows computes authoritative numbers via flutter_desktop/lib/personal_performance.dart
-- (no new performance math in SQL).
-- 1. Private table nohut_private.performance_snapshots (FORCE RLS, owner-only policy, zero direct grants).
-- 2. Windows agent push RPC: public.nohut_agent_report_performance(p_token, p_payload)
--    with strict schema/secret-key validation and monotonic source_revision guard.
-- 3. Authenticated read RPCs:
--      * public.nohut_personal_performance_view(p_device_id, p_client, p_permission_version, p_range)
--        gated on 'shifts.self'; derives employee_id strictly from auth.uid() -> app_users.pos_employee_id.
--      * public.nohut_team_performance_view(p_device_id, p_client, p_permission_version, p_range)
--        gated on 'staff.view'; returns full team snapshot (people, unassigned, totals, note).
begin;

create table nohut_private.performance_snapshots (
  restaurant_id uuid not null references nohut_private.restaurants,
  range_key text not null check (range_key in ('day', 'week', 'month')),
  business_day date not null,
  from_day date not null,
  to_day date not null,
  people jsonb not null check (jsonb_typeof(people) = 'array'),
  unassigned jsonb not null check (jsonb_typeof(unassigned) = 'object'),
  totals jsonb not null check (jsonb_typeof(totals) = 'object'),
  note text not null default '' check (length(note) <= 400),
  calculated_at timestamptz not null,
  source_revision bigint not null check (source_revision > 0),
  updated_at timestamptz not null default now(),
  primary key (restaurant_id, range_key),
  check (from_day <= to_day)
);

alter table nohut_private.performance_snapshots enable row level security;
alter table nohut_private.performance_snapshots force row level security;
do $$
begin
  execute format(
    'create policy performance_snapshots_owner on nohut_private.performance_snapshots for all to %I using(true) with check(true)',
    current_user
  );
end $$;
revoke all on table nohut_private.performance_snapshots from public, anon, authenticated, service_role;

-- 1. Windows Agent Push RPC
create or replace function public.nohut_agent_report_performance(
  p_token text,
  p_payload jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ag nohut_private.windows_agents;
  v_range text;
  v_business_day date;
  v_from_day date;
  v_to_day date;
  v_people jsonb;
  v_unassigned jsonb;
  v_totals jsonb;
  v_note text;
  v_calculated_at timestamptz;
  v_revision bigint;
  v_existing_rev bigint;
  v_now timestamptz := clock_timestamp();
begin
  ag := nohut_private.authenticate_windows_agent(p_token);

  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'invalid_performance_payload' using errcode = '22023';
  end if;
  if nohut_private.contains_forbidden_secret_key(p_payload) then
    raise exception 'credentials_forbidden_in_performance' using errcode = '42501';
  end if;

  v_range := nullif(btrim(coalesce(p_payload->>'range', '')), '');
  if v_range is null or v_range not in ('day', 'week', 'month') then
    raise exception 'invalid_performance_range' using errcode = '22023';
  end if;

  begin
    v_business_day := (p_payload->>'businessDay')::date;
    v_from_day := (p_payload->>'from')::date;
    v_to_day := (p_payload->>'to')::date;
    v_calculated_at := coalesce((p_payload->>'calculatedAt')::timestamptz, v_now);
    v_revision := (p_payload->>'sourceRevision')::bigint;
  exception when others then
    raise exception 'invalid_performance_dates_or_revision' using errcode = '22023';
  end;

  if v_business_day is null or v_from_day is null or v_to_day is null
     or v_from_day > v_to_day or v_revision is null or v_revision <= 0 then
    raise exception 'invalid_performance_dates_or_revision' using errcode = '22023';
  end if;

  v_people := p_payload->'people';
  v_unassigned := p_payload->'unassigned';
  v_totals := p_payload->'totals';
  v_note := coalesce(p_payload->>'note', '');

  if v_people is null or jsonb_typeof(v_people) <> 'array'
     or v_unassigned is null or jsonb_typeof(v_unassigned) <> 'object'
     or v_totals is null or jsonb_typeof(v_totals) <> 'object'
     or length(v_note) > 400 then
    raise exception 'invalid_performance_shape' using errcode = '22023';
  end if;

  select source_revision into v_existing_rev
    from nohut_private.performance_snapshots
   where restaurant_id = ag.restaurant_id and range_key = v_range;

  if v_existing_rev is not null and v_revision < v_existing_rev then
    return jsonb_build_object(
      'status', 'stale_ignored',
      'range', v_range,
      'currentRevision', v_existing_rev
    );
  end if;

  insert into nohut_private.performance_snapshots(
    restaurant_id, range_key, business_day, from_day, to_day,
    people, unassigned, totals, note, calculated_at, source_revision, updated_at
  ) values (
    ag.restaurant_id, v_range, v_business_day, v_from_day, v_to_day,
    v_people, v_unassigned, v_totals, v_note, v_calculated_at, v_revision, v_now
  )
  on conflict (restaurant_id, range_key) do update set
    business_day = excluded.business_day,
    from_day = excluded.from_day,
    to_day = excluded.to_day,
    people = excluded.people,
    unassigned = excluded.unassigned,
    totals = excluded.totals,
    note = excluded.note,
    calculated_at = excluded.calculated_at,
    source_revision = excluded.source_revision,
    updated_at = v_now;

  return jsonb_build_object(
    'status', 'ok',
    'range', v_range,
    'sourceRevision', v_revision
  );
end $$;
revoke all on function public.nohut_agent_report_performance(text, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.nohut_agent_report_performance(text, jsonb) to anon, authenticated;

-- 2. Authenticated Self Read RPC: Performansım (strictly scoped to auth.uid()'s pos_employee_id)
create or replace function public.nohut_personal_performance_view(
  p_device_id uuid,
  p_client text,
  p_permission_version bigint,
  p_range text default 'day'
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := public.nohut_jwt_claim('session_id')::uuid;
  auth_code text;
  u nohut_private.app_users;
  v_range text := coalesce(nullif(btrim(p_range), ''), 'day');
  snap nohut_private.performance_snapshots;
  my_row jsonb;
begin
  if v_range not in ('day', 'week', 'month') then
    raise exception 'invalid_performance_range' using errcode = '22023';
  end if;

  auth_code := nohut_private.authorize(uid, sid, p_device_id, p_client, 'shifts.self', p_permission_version);
  if auth_code <> 'ok' then
    return jsonb_build_object('status', 'forbidden', 'code', auth_code);
  end if;

  select * into u from nohut_private.app_users where user_id = uid;
  if u.pos_employee_id is null then
    return jsonb_build_object(
      'status', 'ok',
      'performance', null,
      'syncMeta', jsonb_build_object('range', v_range, 'hasData', false)
    );
  end if;

  select * into snap
    from nohut_private.performance_snapshots
   where restaurant_id = u.restaurant_id and range_key = v_range;

  if snap.restaurant_id is null then
    return jsonb_build_object(
      'status', 'ok',
      'performance', null,
      'syncMeta', jsonb_build_object('range', v_range, 'hasData', false)
    );
  end if;

  select elem into my_row
    from jsonb_array_elements(snap.people) elem
   where (elem->>'employeeId')::integer = u.pos_employee_id
   limit 1;

  if my_row is null then
    return jsonb_build_object(
      'status', 'ok',
      'performance', jsonb_build_object(
        'range', snap.range_key,
        'from', to_char(snap.from_day, 'YYYY-MM-DD'),
        'to', to_char(snap.to_day, 'YYYY-MM-DD'),
        'orders', 0, 'tables', 0, 'pickups', 0, 'additions', 0, 'cancelled', 0,
        'openOrders', 0, 'salesCents', 0, 'averageCents', null,
        'activeDays', 0, 'workedMinutes', 0,
        'collectionsAttributed', false,
        'note', snap.note
      ),
      'syncMeta', jsonb_build_object(
        'range', snap.range_key,
        'hasData', true,
        'sourceRevision', snap.source_revision,
        'updatedAt', to_char(snap.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
      )
    );
  end if;

  return jsonb_build_object(
    'status', 'ok',
    'performance', jsonb_build_object(
      'range', snap.range_key,
      'from', to_char(snap.from_day, 'YYYY-MM-DD'),
      'to', to_char(snap.to_day, 'YYYY-MM-DD'),
      'orders', coalesce((my_row->>'orders')::int, 0),
      'tables', coalesce((my_row->>'tables')::int, 0),
      'pickups', coalesce((my_row->>'pickups')::int, 0),
      'additions', coalesce((my_row->>'additions')::int, 0),
      'cancelled', coalesce((my_row->>'cancelled')::int, 0),
      'openOrders', coalesce((my_row->>'openOrders')::int, 0),
      'salesCents', coalesce((my_row->>'salesCents')::bigint, 0),
      'averageCents', my_row->'averageCents',
      'activeDays', coalesce((my_row->>'activeDays')::int, 0),
      'workedMinutes', coalesce((my_row->>'workedMinutes')::int, 0),
      'collectionsAttributed', false,
      'note', snap.note
    ),
    'syncMeta', jsonb_build_object(
      'range', snap.range_key,
      'hasData', true,
      'sourceRevision', snap.source_revision,
      'updatedAt', to_char(snap.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    )
  );
end $$;
revoke all on function public.nohut_personal_performance_view(uuid, text, bigint, text) from public, anon, service_role;
grant execute on function public.nohut_personal_performance_view(uuid, text, bigint, text) to authenticated;

-- 3. Authenticated Manager Read RPC: Ekip Performansı (gated on staff.view)
create or replace function public.nohut_team_performance_view(
  p_device_id uuid,
  p_client text,
  p_permission_version bigint,
  p_range text default 'day'
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := public.nohut_jwt_claim('session_id')::uuid;
  auth_code text;
  u nohut_private.app_users;
  v_range text := coalesce(nullif(btrim(p_range), ''), 'day');
  snap nohut_private.performance_snapshots;
begin
  if v_range not in ('day', 'week', 'month') then
    raise exception 'invalid_performance_range' using errcode = '22023';
  end if;

  auth_code := nohut_private.authorize(uid, sid, p_device_id, p_client, 'staff.view', p_permission_version);
  if auth_code <> 'ok' then
    return jsonb_build_object('status', 'forbidden', 'code', auth_code);
  end if;

  select * into u from nohut_private.app_users where user_id = uid;

  select * into snap
    from nohut_private.performance_snapshots
   where restaurant_id = u.restaurant_id and range_key = v_range;

  if snap.restaurant_id is null then
    return jsonb_build_object(
      'status', 'ok',
      'team', null,
      'syncMeta', jsonb_build_object('range', v_range, 'hasData', false)
    );
  end if;

  return jsonb_build_object(
    'status', 'ok',
    'team', jsonb_build_object(
      'range', snap.range_key,
      'businessDay', to_char(snap.business_day, 'YYYY-MM-DD'),
      'from', to_char(snap.from_day, 'YYYY-MM-DD'),
      'to', to_char(snap.to_day, 'YYYY-MM-DD'),
      'people', snap.people,
      'unassigned', snap.unassigned,
      'totals', snap.totals,
      'note', snap.note,
      'calculatedAt', to_char(snap.calculated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    ),
    'syncMeta', jsonb_build_object(
      'range', snap.range_key,
      'hasData', true,
      'sourceRevision', snap.source_revision,
      'updatedAt', to_char(snap.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    )
  );
end $$;
revoke all on function public.nohut_team_performance_view(uuid, text, bigint, text) from public, anon, service_role;
grant execute on function public.nohut_team_performance_view(uuid, text, bigint, text) to authenticated;

commit;
