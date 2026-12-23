-- One inbox for live Yemeksepeti and Migros Yemek orders (owner 2026-12-23),
-- so that they can reach the phones while Nohut POS is off. Prepared only: no
-- restaurant is linked here, nothing calls the store function yet, and the
-- current integrator is not touched. Display copy: the POS keeps the books.
-- Kept: items, amounts, status, note. Never: name, phone, address.

create table nohut_private.platform_links (
  restaurant_id uuid not null references nohut_private.restaurants,
  provider text not null check (provider in ('yemeksepeti', 'migros')),
  chain_id text not null check (chain_id ~ '^[A-Za-z0-9_-]{1,64}$'),
  store_id text not null check (store_id ~ '^[A-Za-z0-9_-]{1,64}$'),
  enabled boolean not null default false,
  rev bigint not null default 0,
  last_order_at timestamptz,
  error text check (length(error) <= 80),
  error_at timestamptz,
  primary key (restaurant_id, provider),
  -- A provider store belongs to one restaurant, never to two.
  unique (provider, chain_id, store_id)
);
create table nohut_private.platform_inbox (
  restaurant_id uuid not null,
  provider text not null,
  order_id text not null check (length(order_id) between 1 and 80),
  created_at timestamptz not null,
  event_at timestamptz not null,
  status text not null check (status in ('Created', 'Picking', 'Invoiced', 'Shipped', 'Delivered', 'Cancelled')),
  payload jsonb not null check (jsonb_typeof(payload) = 'object' and octet_length(payload::text) <= 65536),
  received_at timestamptz not null default now(),
  primary key (restaurant_id, provider, order_id),
  foreign key (restaurant_id, provider) references nohut_private.platform_links
);
create index platform_inbox_recent on nohut_private.platform_inbox (restaurant_id, created_at desc);
alter table nohut_private.platform_links enable row level security;
alter table nohut_private.platform_links force row level security;
alter table nohut_private.platform_inbox enable row level security;
alter table nohut_private.platform_inbox force row level security;
create policy platform_links_owner on nohut_private.platform_links for all to current_user using (true) with check (true);
create policy platform_inbox_owner on nohut_private.platform_inbox for all to current_user using (true) with check (true);
revoke all on nohut_private.platform_links, nohut_private.platform_inbox from public, anon, authenticated, service_role;

-- The order as the phones show it, built from known fields only: whatever else
-- a provider sends (name, phone, address) is dropped here. Null = unusable.
create function nohut_private.platform_inbox_order(p_provider text, o jsonb) returns jsonb
language plpgsql stable set search_path = '' as $$
declare
  r jsonb;
begin
  if jsonb_typeof(o) is distinct from 'object' or coalesce(o->>'orderId', '') !~ '^[A-Za-z0-9._:-]{1,80}$'
     or coalesce(o->>'totalCents', '') !~ '^[0-9]{1,8}$' or jsonb_typeof(o->'lines') is distinct from 'array'
     -- A full time with its zone: Postgres would also take "yesterday".
     or coalesce(o->>'createdAt', '') !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(Z|[+-]\d\d:\d\d)$'
     or coalesce(o->>'eventAt', o->>'createdAt') !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(Z|[+-]\d\d:\d\d)$'
     or coalesce(o->>'status', '') not in ('Created', 'Picking', 'Invoiced', 'Shipped', 'Delivered', 'Cancelled') then
    return null;
  end if;
  select jsonb_build_object(
      'source', case p_provider when 'yemeksepeti' then 'Yemeksepeti' else 'Migros Yemek' end,
      'packageId', o->>'orderId', 'orderNumber', left(coalesce(nullif(btrim(o->>'orderNumber'), ''), o->>'orderId'), 64),
      'createdAt', to_char((o->>'createdAt')::timestamptz at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
      'status', o->>'status', 'totalCents', (o->>'totalCents')::bigint,
      'paymentType', left(coalesce(o->>'paymentType', ''), 48),
      'pickup', coalesce(o->'pickup' = 'true'::jsonb, false),
      'customerNote', left(coalesce(o->>'customerNote', ''), 300),
      'lines', coalesce(jsonb_agg(jsonb_build_object(
          'name', left(coalesce(l.v->>'name', ''), 160),
          'qty', (l.v->>'qty')::int, 'unitPriceCents', coalesce((l.v->>'unitPriceCents')::bigint, 0))
        || (select jsonb_object_agg(k, (select coalesce(jsonb_agg(left(x #>> '{}', 120)), '[]'::jsonb)
              from jsonb_array_elements(case when jsonb_typeof(l.v->k) = 'array' then l.v->k else '[]' end) x
              where jsonb_typeof(x) = 'string'))
            from unnest(array['options', 'removed', 'extras']) k) order by l.n)
        filter (where (l.v->>'qty')::int > 0), '[]'::jsonb))
    into r
    from jsonb_array_elements(o->'lines') with ordinality l(v, n) where l.n <= 200;
  return case when r->>'createdAt' is not null then r end;
exception when data_exception or datatype_mismatch then
  return null;
end $$;

-- Called only by our server after it checked the provider's signature. The
-- restaurant comes from the link, never from the message. Sending the same
-- order again, or late, changes nothing.
create function public.nohut_platform_inbox_store(p_provider text, p_chain text, p_store text, p_orders jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  link nohut_private.platform_links;
  cur nohut_private.platform_inbox;
  raw jsonb;
  o jsonb;
  ev timestamptz;
  stored int := 0;
  same int := 0;
  bad int := 0;
  queued int := 0;
begin
  if jsonb_typeof(p_orders) is distinct from 'array' or jsonb_array_length(p_orders) > 300
     or octet_length(p_orders::text) > 2097152 then
    raise exception 'invalid orders' using errcode = '22023';
  end if;
  select * into link from nohut_private.platform_links l
   where l.provider = p_provider and l.chain_id = p_chain and l.store_id = p_store and l.enabled for update;
  if not found then return jsonb_build_object('status', 'unknown_store'); end if;

  for raw in select v from jsonb_array_elements(p_orders) v loop
    o := nohut_private.platform_inbox_order(p_provider, raw);
    ev := null;
    begin
      ev := coalesce((raw->>'eventAt')::timestamptz, (o->>'createdAt')::timestamptz);
    exception when data_exception then null; end;
    -- A time in the future would block every later change of the order.
    if o is null or ev is null or greatest(ev, (o->>'createdAt')::timestamptz) > now() + interval '10 minutes' then
      bad := bad + 1;
      continue;
    end if;
    select * into cur from nohut_private.platform_inbox i
     where i.restaurant_id = link.restaurant_id and i.provider = p_provider and i.order_id = o->>'packageId';
    if found then
      -- The order keeps the time it was first given.
      o := o || jsonb_build_object('createdAt', cur.payload->'createdAt');
      if ev < cur.event_at or o = cur.payload
         or cur.status in ('Delivered', 'Cancelled') and o->>'status' not in ('Delivered', 'Cancelled') then
        same := same + 1;
        continue;
      end if;
      update nohut_private.platform_inbox i set payload = o, status = o->>'status', event_at = ev
       where i.restaurant_id = link.restaurant_id and i.provider = p_provider and i.order_id = cur.order_id;
    else
      insert into nohut_private.platform_inbox(restaurant_id, provider, order_id, created_at, event_at, status, payload)
        values (link.restaurant_id, p_provider, o->>'packageId', (o->>'createdAt')::timestamptz, ev, o->>'status', o);
      if o->>'status' in ('Created', 'Picking', 'Invoiced') and (o->>'createdAt')::timestamptz > now() - interval '30 minutes' then
        with added as (
          insert into nohut_private.cloud_notifications(restaurant_id, notification_id, category, severity,
            required_permission, allowed_clients, title, body, created_at, source_revision)
          values (link.restaurant_id, p_provider || ':' || (o->>'packageId') || ':new', 'order.platform', 'urgent', 'online.view',
            array['windows', 'personel', 'yonetici'], (o->>'source') || ' · Yeni sipariş ' || (o->>'orderNumber'),
            coalesce(nohut_private.order_alert_text(o), ''), (o->>'createdAt')::timestamptz, 1)
          on conflict do nothing returning notification_id)
        insert into nohut_private.app_push_outbox(restaurant_id, notification_id)
          select link.restaurant_id, notification_id from added on conflict do nothing;
        if found then queued := queued + 1; end if;
      end if;
    end if;
    stored := stored + 1;
  end loop;

  update nohut_private.platform_links l set
    rev = l.rev + case when stored > 0 then 1 else 0 end,
    last_order_at = case when stored > 0 then now() else l.last_order_at end,
    error = case when bad > 0 then 'invalid_orders:' || bad end, error_at = case when bad > 0 then now() end
   where l.restaurant_id = link.restaurant_id and l.provider = p_provider;
  return jsonb_build_object('status', 'ok', 'stored', stored, 'unchanged', same, 'invalid', bad, 'queued', queued);
end $$;

-- Phones: today's orders (Istanbul) and older ones still open. p_rev = the
-- copy the phone already has; the list is sent again only when it changed.
create function public.nohut_platform_inbox_view(
  p_device_id uuid, p_client text, p_permission_version bigint, p_rev text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  rid uuid;
  today timestamptz := date_trunc('day', now() at time zone 'Europe/Istanbul') at time zone 'Europe/Istanbul';
  mark text;
begin
  if uid is null or sid is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'online.view', p_permission_version) is distinct from 'ok' then
    return jsonb_build_object('status', 'forbidden');
  end if;
  select u.restaurant_id into rid from nohut_private.app_users u where u.user_id = uid;
  select to_char(today at time zone 'Europe/Istanbul', 'YYYYMMDD') || ':' || string_agg(l.rev::text, '.' order by l.provider) into mark
    from nohut_private.platform_links l where l.restaurant_id = rid and l.enabled;
  if mark is null then return jsonb_build_object('status', 'empty'); end if;
  return jsonb_build_object('status', 'ok', 'rev', mark) || case when p_rev = mark then '{}'::jsonb else jsonb_build_object('orders',
    (select coalesce(jsonb_agg(x.payload order by x.created_at desc), '[]'::jsonb) from (
       select i.payload, i.created_at from nohut_private.platform_inbox i
         join nohut_private.platform_links l on l.restaurant_id = i.restaurant_id and l.provider = i.provider and l.enabled
        where i.restaurant_id = rid and i.created_at > now() - interval '3 days'
          and (i.created_at >= today or i.status not in ('Delivered', 'Cancelled'))
        order by i.created_at desc limit 300) x)) end;
end $$;

revoke all on function nohut_private.platform_inbox_order(text, jsonb),
  public.nohut_platform_inbox_store(text, text, text, jsonb),
  public.nohut_platform_inbox_view(uuid, text, bigint, text) from public, anon, authenticated, service_role;
grant execute on function public.nohut_platform_inbox_store(text, text, text, jsonb) to service_role;
grant execute on function public.nohut_platform_inbox_view(uuid, text, bigint, text) to authenticated;
