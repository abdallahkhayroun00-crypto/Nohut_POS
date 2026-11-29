-- Authorised read projection for the Yönetici dashboard (OwnerOverview, one business day).
-- JWT identity only; requires `dashboard.view` for the calling client. Staff statistics
-- and reviews are intentionally not derived here (returned empty, never invented).
begin;

create function public.nohut_owner_overview(p_device_id uuid, p_client text, p_day date default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  verdict text;
  rid uuid;
  d date;
  cash bigint; card bigint;
  orders_json jsonb; open_json jsonb; online_json jsonb; hourly_json jsonb; emps jsonb;
begin
  if uid is null or sid is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if not found then return jsonb_build_object('status', 'unknown_user'); end if;
  verdict := nohut_private.authorize(uid, sid, p_device_id, p_client, 'dashboard.view', u.permission_version);
  if verdict <> 'ok' then return jsonb_build_object('status', verdict); end if;
  rid := u.restaurant_id;
  d := coalesce(p_day, (now() at time zone 'Europe/Istanbul')::date);

  select coalesce(sum(p.net_kurus) filter (where p.method = 'nakit'), 0),
         coalesce(sum(p.net_kurus) filter (where p.method = 'kart'), 0)
    into cash, card
    from nohut_private.payments p
    join nohut_private.orders o on o.restaurant_id = p.restaurant_id and o.order_id = p.order_id
   where p.restaurant_id = rid and p.deleted_at is null and not p.reversed
     and o.deleted_at is null and not o.cancelled and o.business_day = d;

  with day_orders as (
    select o.*, t.label as table_label
      from nohut_private.orders o
      left join nohut_private.pos_tables t on t.restaurant_id = o.restaurant_id and t.table_id = o.table_id
     where o.restaurant_id = rid and o.deleted_at is null and o.business_day = d
  ), shaped as (
    select o.order_id, o.opened_at, o.channel, o.closed_at, o.cancelled,
           jsonb_build_object(
             'id', case when o.local_order_id ~ '^[0-9]+$' then o.local_order_id::bigint else null end,
             'dailyNumber', o.daily_number,
             'source', case o.channel when 'masa' then 'Masa' when 'gel_al' then 'Gel-Al'
                         when 'trendyol' then 'Trendyol Go' when 'yemeksepeti' then 'Yemeksepeti' else 'Migros Yemek' end,
             'table', case when o.table_label ~ '^[0-9]+$' then o.table_label::int else null end,
             'createdAt', o.opened_at, 'closed', o.closed_at is not null, 'cancelled', o.cancelled,
             'status', o.status, 'totalCents', coalesce(o.total_kurus, 0),
             'paidCents', o.paid_kurus, 'dueCents', o.due_kurus) as j
      from day_orders o
  )
  select coalesce(jsonb_agg(j order by opened_at) filter (where not cancelled), '[]'::jsonb),
         coalesce(jsonb_agg(j order by opened_at) filter (where not cancelled and closed_at is null and channel in ('masa', 'gel_al')), '[]'::jsonb),
         coalesce(jsonb_agg(j order by opened_at) filter (where not cancelled and channel in ('trendyol', 'yemeksepeti', 'migros')), '[]'::jsonb)
    into orders_json, open_json, online_json
    from shaped;

  select coalesce(jsonb_agg(coalesce(c.n, 0) order by h.h), '[]'::jsonb) into hourly_json
    from generate_series(0, 23) as h(h)
    left join (
      select extract(hour from (o.opened_at at time zone 'Europe/Istanbul'))::int as hr, count(*)::int as n
        from nohut_private.orders o
       where o.restaurant_id = rid and o.deleted_at is null and not o.cancelled and o.business_day = d
       group by 1) c on c.hr = h.h;

  select coalesce(jsonb_agg(jsonb_build_object('name', e.display_name, 'active', e.active) order by e.display_name), '[]'::jsonb) into emps
    from nohut_private.employees e where e.restaurant_id = rid and e.deleted_at is null;

  return jsonb_build_object('status', 'ok', 'overview', jsonb_build_object(
    'day', d, 'cashCents', cash, 'cardCents', card,
    'orderCount', jsonb_array_length(orders_json),
    'orders', orders_json, 'openAccounts', open_json, 'online', online_json,
    'staff', '[]'::jsonb, 'hourly', hourly_json, 'reviews', '[]'::jsonb, 'employees', emps));
end $$;
revoke all on function public.nohut_owner_overview(uuid, text, date) from public, anon, authenticated, service_role;
grant execute on function public.nohut_owner_overview(uuid, text, date) to authenticated;

commit;
