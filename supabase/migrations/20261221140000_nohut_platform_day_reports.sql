-- Owner 2026-12-21 ("make it in supabase"): Yemeksepeti and Migros Yemek
-- partner-panel reports imported on the Windows POS (CSV, PR #141) reach the
-- cloud. Windows sends its whole set of day declarations as one typed_platform
-- event with source key 'reports:core' (the same route as 'audit:tgo', so the
-- sync whitelists need no change). Additive:
--   * new table nohut_private.platform_day_reports (one row per platform/day);
--   * imported orders become nohut_private.orders rows (channel yemeksepeti /
--     migros, local_order_id 'report:<platform>:<id>', status Delivered or
--     Cancelled), so Genel Bakış, Bu Ay and reports in the cloud see them;
--   * apply_typed_platform gets one branch at the top. Nothing is dropped.
-- No customer data: only order id, Istanbul time, gross, platform net, status.

create table if not exists nohut_private.platform_day_reports (
  restaurant_id uuid not null references nohut_private.restaurants(restaurant_id),
  platform text not null check (platform in ('yemeksepeti', 'migros')),
  business_day date not null,
  gross_kurus bigint not null check (gross_kurus between 0 and 100000000000),
  order_count integer check (order_count between 0 and 1000000),
  reported_net_kurus bigint check (reported_net_kurus between 0 and 100000000000),
  imported_orders integer not null default 0 check (imported_orders >= 0),
  voided boolean not null default false,
  local_updated_at timestamptz not null,
  source_revision bigint not null check (source_revision >= 0),
  updated_at timestamptz not null default clock_timestamp(),
  primary key (restaurant_id, platform, business_day)
);
alter table nohut_private.platform_day_reports enable row level security;
alter table nohut_private.platform_day_reports force row level security;
do $policy$ begin
  if not exists (select 1 from pg_policies where schemaname = 'nohut_private' and tablename = 'platform_day_reports') then
    execute format('create policy platform_day_reports_owner on nohut_private.platform_day_reports for all to %I using (true) with check (true)', current_user);
  end if;
end $policy$;
revoke all on nohut_private.platform_day_reports from public, anon, authenticated, service_role;

create or replace function nohut_private.apply_platform_reports(p_restaurant uuid, p_revision bigint, p jsonb)
returns void
language plpgsql
set search_path to ''
as $function$
declare
  d jsonb; o jsonb;
  plat text; dday date; at timestamptz; local_id text;
  keep text[] := '{}';
  seen_days text[] := '{}';
begin
  perform nohut_private.command_shape(p, '{"source_updated_at":"string","days":"array"}');
  if jsonb_array_length(p->'days') > 5000 then
    raise exception 'too many report days' using errcode = '22023'; end if;
  for d in select value from jsonb_array_elements(p->'days') loop
    perform nohut_private.command_shape(d,
      '{"platform":"string","day":"string","gross_kurus":"integer","voided":"boolean","updated_at":"string","orders":"array"}',
      '{"order_count":"nullable_integer","reported_net_kurus":"nullable_integer"}');
    plat := d->>'platform';
    if plat not in ('yemeksepeti', 'migros') or d->>'day' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
      raise exception 'invalid report day' using errcode = '22023'; end if;
    dday := (d->>'day')::date;
    if (plat || ':' || dday::text) = any(seen_days) then
      raise exception 'duplicate report day' using errcode = '22023'; end if;
    seen_days := seen_days || (plat || ':' || dday::text);
    if (d->>'gross_kurus')::bigint not between 0 and 100000000000
      or coalesce((d->>'order_count')::bigint, 0) not between 0 and 1000000
      or coalesce((d->>'reported_net_kurus')::bigint, 0) not between 0 and (d->>'gross_kurus')::bigint
      or jsonb_array_length(d->'orders') > 2000 then
      raise exception 'invalid report amounts' using errcode = '22023'; end if;

    insert into nohut_private.platform_day_reports as r(restaurant_id, platform, business_day, gross_kurus,
        order_count, reported_net_kurus, imported_orders, voided, local_updated_at, source_revision, updated_at)
      values (p_restaurant, plat, dday, (d->>'gross_kurus')::bigint, (d->>'order_count')::integer,
        (d->>'reported_net_kurus')::bigint, jsonb_array_length(d->'orders'), (d->>'voided')::boolean,
        (d->>'updated_at')::timestamptz, p_revision, clock_timestamp())
      on conflict (restaurant_id, platform, business_day) do update set
        gross_kurus = excluded.gross_kurus, order_count = excluded.order_count,
        reported_net_kurus = excluded.reported_net_kurus, imported_orders = excluded.imported_orders,
        voided = excluded.voided, local_updated_at = excluded.local_updated_at,
        source_revision = excluded.source_revision, updated_at = excluded.updated_at;

    if (d->>'voided')::boolean then continue; end if;
    for o in select value from jsonb_array_elements(d->'orders') loop
      perform nohut_private.command_shape(o,
        '{"id":"string","opened_at":"string","gross_kurus":"integer","status":"string"}',
        '{"net_kurus":"nullable_integer"}');
      if length(o->>'id') not between 1 and 80 or o->>'status' not in ('delivered', 'cancelled')
        or (o->>'gross_kurus')::bigint not between 0 and 100000000000
        or o->>'opened_at' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\+03:00$' then
        raise exception 'invalid report order' using errcode = '22023'; end if;
      at := (o->>'opened_at')::timestamptz;
      if (at at time zone 'Europe/Istanbul')::date <> dday then
        raise exception 'report order outside its day' using errcode = '22023'; end if;
      local_id := 'report:' || plat || ':' || (o->>'id');
      if local_id = any(keep) then
        raise exception 'report order on two days' using errcode = '22023'; end if;
      keep := keep || local_id;
      insert into nohut_private.orders as x(restaurant_id, order_id, local_order_id, channel, table_id,
          opened_at, closed_at, business_day, status, total_kurus, entity_version, source_revision, updated_at,
          deleted_at, paid_kurus, due_kurus, cancelled, table_released, platform_collection, delivered_at, cancelled_at)
        values (p_restaurant, md5(p_restaurant::text || ':' || local_id)::uuid, local_id, plat, null,
          at, at, dday, case when o->>'status' = 'delivered' then 'Delivered' else 'Cancelled' end,
          (o->>'gross_kurus')::bigint, 1, p_revision, clock_timestamp(),
          null, 0, 0, o->>'status' = 'cancelled', false, 'Unknown',
          case when o->>'status' = 'delivered' then at end, case when o->>'status' = 'cancelled' then at end)
        on conflict (restaurant_id, local_order_id) do update set
          opened_at = excluded.opened_at, closed_at = excluded.closed_at, business_day = excluded.business_day,
          status = excluded.status, total_kurus = excluded.total_kurus, cancelled = excluded.cancelled,
          delivered_at = excluded.delivered_at, cancelled_at = excluded.cancelled_at, deleted_at = null,
          entity_version = x.entity_version + 1, source_revision = excluded.source_revision,
          updated_at = excluded.updated_at
        where x.channel = excluded.channel
          and (x.deleted_at is not null or x.status is distinct from excluded.status
            or x.total_kurus is distinct from excluded.total_kurus or x.opened_at is distinct from excluded.opened_at);
    end loop;
  end loop;

  -- Full set: days and orders no longer declared on Windows leave the cloud too.
  delete from nohut_private.platform_day_reports r
   where r.restaurant_id = p_restaurant and not ((r.platform || ':' || r.business_day::text) = any(seen_days));
  update nohut_private.orders x set deleted_at = clock_timestamp(), entity_version = x.entity_version + 1,
         source_revision = p_revision, updated_at = clock_timestamp()
   where x.restaurant_id = p_restaurant and x.local_order_id like 'report:%' and x.deleted_at is null
     and not (x.local_order_id = any(keep));
end $function$;

revoke all on function nohut_private.apply_platform_reports(uuid, bigint, jsonb) from public, anon, authenticated, service_role;

-- Route 'reports:core' like 'audit:tgo': one branch at the top of apply_typed_platform.
do $patch$
declare
  f text;
  anchor text := E'  if p_source=''audit:tgo'' then\n';
begin
  f := pg_get_functiondef('nohut_private.apply_typed_platform(uuid, bigint, text, jsonb)'::regprocedure);
  if position('apply_platform_reports' in f) > 0 then return; end if;
  if position(anchor in f) = 0 then raise exception 'apply_typed_platform anchor not found'; end if;
  f := replace(f, anchor,
       E'  if p_source=''reports:core'' then\n'
    || E'    perform nohut_private.apply_platform_reports(p_restaurant,p_revision,p);\n'
    || E'    return;\n'
    || E'  end if;\n'
    || anchor);
  execute f;
end $patch$;
