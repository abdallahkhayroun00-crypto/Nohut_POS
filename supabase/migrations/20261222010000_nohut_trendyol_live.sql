-- Trendyol GO straight from its API, without the Windows POS (owner
-- 2026-12-21). The trendyol-live function reads orders and reviews (GET only)
-- with the server-side secrets and stores a display copy here; phones read
-- that copy. Nothing here writes orders, payments or any POS record.
-- Kept: items, amounts, status, note. Never: name, phone, address.

create table nohut_private.trendyol_live (
  restaurant_id uuid primary key references nohut_private.restaurants,
  orders jsonb not null default '[]'::jsonb check (jsonb_typeof(orders) = 'array'),
  orders_rev bigint not null default 0,
  orders_at timestamptz,
  reviews jsonb not null default '[]'::jsonb check (jsonb_typeof(reviews) = 'array'),
  reviews_at timestamptz,
  reviews_tried_at timestamptz,
  error text check (error is null or length(error) <= 80),
  error_at timestamptz
);
-- The scheduler's own key: only the database and the function ever see it.
create table nohut_private.trendyol_live_key (
  one boolean primary key default true check (one),
  key text not null default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')
);
insert into nohut_private.trendyol_live_key default values;
alter table nohut_private.trendyol_live enable row level security;
alter table nohut_private.trendyol_live_key enable row level security;
revoke all on nohut_private.trendyol_live, nohut_private.trendyol_live_key from public, anon, authenticated, service_role;

-- Who gets a push is decided in one place for the POS and for this function.
create function nohut_private.app_push_claim(p_restaurant uuid)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  messages jsonb;
begin
  with c as (
    update nohut_private.app_push_outbox o set claimed_at = now()
     where o.restaurant_id = p_restaurant and o.claimed_at is null
       and o.created_at > now() - interval '30 minutes'
     returning o.restaurant_id, o.notification_id)
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', n.notification_id, 'title', n.title, 'body', n.body, 'category', n.category,
      'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
    into messages
    from c
    join nohut_private.cloud_notifications n
      on n.restaurant_id = c.restaurant_id and n.notification_id = c.notification_id
    join nohut_private.app_users u on u.restaurant_id = n.restaurant_id
    join nohut_private.app_push_subs s on s.user_id = u.user_id
   where s.client = any(n.allowed_clients)
     and (n.recipient_employee_local_id is null or n.recipient_employee_local_id = u.pos_employee_id)
     and nohut_private.wants_alerts(u.user_id)
     and nohut_private.authorize(u.user_id, s.session_id, s.device_id, s.client,
           coalesce(n.required_permission, 'menu.view'), u.permission_version) = 'ok';
  delete from nohut_private.app_push_outbox where created_at < now() - interval '2 days';
  return jsonb_build_object('messages', messages);
end $$;
revoke all on function nohut_private.app_push_claim(uuid) from public, anon, authenticated, service_role;

create or replace function public.nohut_agent_app_push_claim(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ag nohut_private.windows_agents;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  return nohut_private.app_push_claim(ag.restaurant_id);
end $$;

create function public.nohut_trendyol_push_claim(p_restaurant uuid)
returns jsonb language sql security definer set search_path = '' as $$
  select nohut_private.app_push_claim(p_restaurant);
$$;

create function public.nohut_trendyol_live_begin(p_key text, p_restaurant uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  due boolean;
begin
  if not exists (select 1 from nohut_private.trendyol_live_key k where k.key = p_key) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  insert into nohut_private.trendyol_live(restaurant_id) values (p_restaurant) on conflict do nothing;
  -- Reviews change slowly: one read every 5 minutes.
  update nohut_private.trendyol_live set reviews_tried_at = now()
   where restaurant_id = p_restaurant
     and (reviews_tried_at is null or reviews_tried_at < now() - interval '5 minutes');
  due := found;
  return jsonb_build_object('status', 'ok', 'reviewsDue', due);
end $$;

-- Null parts were not read this time and keep their last copy.
create function public.nohut_trendyol_live_store(
  p_restaurant uuid, p_orders jsonb, p_reviews jsonb, p_error text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  cur nohut_private.trendyol_live;
  queued integer;
begin
  select * into strict cur from nohut_private.trendyol_live where restaurant_id = p_restaurant for update;
  if octet_length(coalesce(p_orders, '[]')::text) + octet_length(coalesce(p_reviews, '[]')::text) > 2097152 then
    raise exception 'payload too large' using errcode = '22023';
  end if;
  update nohut_private.trendyol_live set
    orders = coalesce(p_orders, orders),
    orders_rev = orders_rev + case when p_orders is distinct from orders and p_orders is not null then 1 else 0 end,
    orders_at = case when p_orders is null then orders_at else now() end,
    reviews = coalesce(p_reviews, reviews),
    reviews_at = case when p_reviews is null then reviews_at else now() end,
    error = left(p_error, 80), error_at = case when p_error is null then null else now() end
   where restaurant_id = p_restaurant;

  -- Same ids as Nohut POS (tgo:<package>:new, review:<key>), so an event
  -- alerts once whichever of the two sees it first.
  with fresh as (
    select 'tgo:' || (o->>'packageId') || ':new' as id, 'order.platform' as category, 'urgent' as severity,
           'online.view' as permission, 'Trendyol Go · Yeni sipariş ' || (o->>'orderNumber') as title,
           '' as body, (o->>'createdAt')::timestamptz as at
      from jsonb_array_elements(coalesce(p_orders, '[]')) o
     where o->>'status' = 'Created' and (o->>'createdAt')::timestamptz > now() - interval '30 minutes'
    union all
    select 'review:' || (r->>'key'), 'review',
           case when (r->>'average')::int <= 25 then 'urgent' else 'warning' end, 'reviews.reply',
           'Yeni Yorum · Trendyol Go',
           btrim(coalesce(to_char((r->>'average')::int / 10.0, 'FM0.0') || ' ★ ', '') || left(coalesce(r->>'comment', ''), 120)),
           now()
      from jsonb_array_elements(coalesce(p_reviews, '[]')) r
     where cur.reviews_at is not null  -- the first read is history, not news
       and (r->>'createdAt')::timestamptz > now() - interval '24 hours'
       and not exists (select 1 from jsonb_array_elements(cur.reviews) old where old->>'key' = r->>'key')
  ), added as (
    insert into nohut_private.cloud_notifications(restaurant_id, notification_id, category, severity,
      required_permission, allowed_clients, title, body, created_at, source_revision)
    select p_restaurant, f.id, f.category, f.severity, f.permission,
           case f.category when 'review' then array['windows', 'yonetici']
             else array['windows', 'personel', 'yonetici'] end, left(f.title, 200), f.body, f.at, 1
      from fresh f
    on conflict do nothing
    returning notification_id)
  insert into nohut_private.app_push_outbox(restaurant_id, notification_id)
  select p_restaurant, notification_id from added on conflict do nothing;
  get diagnostics queued = row_count;
  return jsonb_build_object('status', 'ok', 'queued', queued);
end $$;

-- Phones. p_rev = the copy the phone already has; the list is sent again only
-- when it changed.
create function public.nohut_trendyol_live_view(
  p_device_id uuid, p_client text, p_permission_version bigint, p_part text, p_rev bigint default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  op text := case p_part when 'orders' then 'online.view' when 'reviews' then 'reviews.view' end;
  t nohut_private.trendyol_live;
begin
  if uid is null or sid is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if op is null then return jsonb_build_object('status', 'invalid_part'); end if;
  if nohut_private.authorize(uid, sid, p_device_id, p_client, op, p_permission_version) is distinct from 'ok' then
    return jsonb_build_object('status', 'forbidden');
  end if;
  select l.* into t from nohut_private.trendyol_live l
    join nohut_private.app_users u on u.restaurant_id = l.restaurant_id where u.user_id = uid;
  if p_part = 'reviews' then
    if t.reviews_at is null then return jsonb_build_object('status', 'empty'); end if;
    return jsonb_build_object('status', 'ok', 'reviews', t.reviews,
      'updatedAt', to_char(t.reviews_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
  end if;
  if t.orders_at is null then return jsonb_build_object('status', 'empty'); end if;
  return jsonb_build_object('status', 'ok', 'rev', t.orders_rev,
    'fresh', t.orders_at > now() - interval '3 minutes',
    'updatedAt', to_char(t.orders_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))
    || case when p_rev = t.orders_rev then '{}'::jsonb else jsonb_build_object('orders', t.orders) end;
end $$;

revoke all on function public.nohut_trendyol_push_claim(uuid),
  public.nohut_trendyol_live_begin(text, uuid),
  public.nohut_trendyol_live_store(uuid, jsonb, jsonb, text),
  public.nohut_trendyol_live_view(uuid, text, bigint, text, bigint) from public, anon, authenticated, service_role;
grant execute on function public.nohut_trendyol_push_claim(uuid),
  public.nohut_trendyol_live_begin(text, uuid),
  public.nohut_trendyol_live_store(uuid, jsonb, jsonb, text) to service_role;
grant execute on function public.nohut_trendyol_live_view(uuid, text, bigint, text, bigint) to authenticated;

-- Every 30 seconds on Supabase. Plain Postgres (CI) has no pg_cron/pg_net.
do $do$
begin
  if (select count(*) from pg_available_extensions where name in ('pg_cron', 'pg_net')) = 2 then
    create extension if not exists pg_cron;
    create extension if not exists pg_net with schema extensions;
    execute $fn$
      create function nohut_private.trendyol_live_tick() returns void
      language sql security definer set search_path = '' as $body$
        select net.http_post(
          url := 'https://bccwdutmrkptupiwbnwf.supabase.co/functions/v1/trendyol-live',
          headers := jsonb_build_object('Content-Type', 'application/json',
            'x-nohut-key', (select key from nohut_private.trendyol_live_key)),
          body := '{}'::jsonb, timeout_milliseconds := 25000);
      $body$
    $fn$;
    revoke all on function nohut_private.trendyol_live_tick() from public, anon, authenticated, service_role;
    perform cron.schedule('nohut-trendyol-live', '30 seconds', 'select nohut_private.trendyol_live_tick()');
    perform cron.schedule('nohut-cron-history', '17 3 * * *',
      $c$delete from cron.job_run_details where end_time < now() - interval '2 days'$c$);
  end if;
end $do$;
