-- REVIEW ONLY: apply in disposable PostgreSQL; no business rows are modified.
-- Authorised read projection for the Personel / Yönetici apps (StaffState).
-- Identity comes ONLY from the verified JWT; the caller must hold `tables.view`
-- for THIS client; the menu needs `menu.view`. Nothing is returned for revoked,
-- inactive or unauthorised sessions. Customer phone/name are never included here
-- (they need `pickup.contact.view` and a separate projection).
begin;

create or replace function public.nohut_staff_state(p_device_id uuid, p_client text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  verdict text;
  rid uuid;
  menu jsonb := '[]'::jsonb;
  orders_json jsonb;
  emps jsonb;
begin
  if uid is null or sid is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if not found then return jsonb_build_object('status', 'unknown_user'); end if;
  verdict := nohut_private.authorize(uid, sid, p_device_id, p_client, 'tables.view', u.permission_version);
  if verdict <> 'ok' then return jsonb_build_object('status', verdict); end if;
  rid := u.restaurant_id;

  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'menu.view', u.permission_version) = 'ok' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', p.local_id,
      'name', coalesce(v.display_name_tr, v.label_tr),
      'category', coalesce(v.category_key, ''),
      'price', v.price_kurus / 100.0,
      'active', v.active and not v.internal_only,
      'soldOut', not v.available
    ) order by v.category_key, coalesce(v.display_name_tr, v.label_tr)), '[]'::jsonb) into menu
      from nohut_private.products p
      join nohut_private.product_versions v
        on v.restaurant_id = p.restaurant_id and v.product_id = p.product_id and v.product_version_id = p.current_version_id
     where p.restaurant_id = rid and p.deleted_at is null and v.deleted_at is null and p.local_id is not null;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('id', m.local_id, 'name', e.display_name, 'active', e.active)
           order by e.display_name), '[]'::jsonb) into emps
    from nohut_private.employees e
    join nohut_private.employee_source_ids m on m.restaurant_id = e.restaurant_id and m.employee_id = e.employee_id
    where e.restaurant_id = rid and e.deleted_at is null;

  select coalesce(jsonb_agg(jsonb_build_object(
      'id', case when o.local_order_id ~ '^[0-9]+$' then o.local_order_id::bigint else null end,
      'dailyNumber', o.daily_number,
      'numberDay', o.number_day,
      'source', case o.channel when 'masa' then 'Masa' else 'Gel-Al' end,
      'table', case when t.label ~ '^(Masa )?[0-9]+$' then regexp_replace(t.label, '^Masa ', '')::int else null end,
      'createdAt', o.opened_at,
      'serviceStatus', o.service_status,
      'customer', case when o.channel = 'gel_al' then jsonb_build_object('time', o.pickup_time, 'channel',
          case o.pickup_channel when 'Telefon' then 'Telefon' else 'Tezgahtan' end) else null end,
      'totalCents', coalesce(o.total_kurus, 0),
      'paidCents', o.paid_kurus,
      'dueCents', o.due_kurus,
      'serviceStartedAt', o.service_started_at,
      'readyAt', o.ready_at,
      'deliveredAt', o.delivered_at,
      'batches', coalesce((
        select jsonb_agg(jsonb_build_object(
            'id', b.local_batch_id, 'at', b.created_at, 'staff', b.staff_label_at_sale,
            'lines', coalesce((
              select jsonb_agg(jsonb_build_object(
                  'key', i.local_line_key, 'productId', i.source_product_local_id, 'name', i.sale_label,
                  'qty', i.qty, 'price', i.unit_price_kurus / 100.0, 'voided', i.voided, 'correction', i.correction)
                order by i.item_id)
                from nohut_private.order_items i
               where i.restaurant_id = b.restaurant_id and i.order_id = b.order_id and i.batch_id = b.batch_id and i.deleted_at is null
            ), '[]'::jsonb)) order by b.created_at, b.batch_id)
          from nohut_private.order_batches b
         where b.restaurant_id = o.restaurant_id and b.order_id = o.order_id and b.deleted_at is null
      ), '[]'::jsonb),
      'guestChecks', coalesce((
        select jsonb_agg(jsonb_build_object('id', g.local_id, 'name', g.label, 'balanceCents', g.balance_kurus) order by g.local_id)
          from nohut_private.guest_checks g
         where g.restaurant_id = o.restaurant_id and g.order_id = o.order_id and g.deleted_at is null
      ), '[]'::jsonb)
    ) order by o.opened_at), '[]'::jsonb) into orders_json
    from nohut_private.orders o
    left join nohut_private.pos_tables t on t.restaurant_id = o.restaurant_id and t.table_id = o.table_id
   where o.restaurant_id = rid and o.deleted_at is null and o.closed_at is null and o.status <> 'closed' and not o.cancelled and not o.table_released
     and o.channel in ('masa', 'gel_al');

  return jsonb_build_object(
    'status', 'ok',
    'state', jsonb_build_object(
      'floorPlan', '{}'::jsonb,
      'employees', emps,
      'localMenu', menu,
      'orders', orders_json,
      'onlineOrders', '[]'::jsonb,
      'staffNotices', '[]'::jsonb,
      'platformWritable', '{}'::jsonb
    )
  );
end $$;
revoke all on function public.nohut_staff_state(uuid, text) from public, anon, authenticated, service_role;
grant execute on function public.nohut_staff_state(uuid, text) to authenticated;

commit;


-- Authorised read projection for the Yönetici dashboard (OwnerOverview, one business day).
-- JWT identity only; requires `dashboard.view` for the calling client. Staff statistics
-- and reviews are intentionally not derived here (returned empty, never invented).
begin;

create or replace function public.nohut_owner_overview(p_device_id uuid, p_client text, p_day date default null)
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
    select o.order_id, o.opened_at, o.channel, o.closed_at, o.cancelled, o.status, o.table_released,
           jsonb_build_object(
             'id', case when o.local_order_id ~ '^[0-9]+$' then o.local_order_id::bigint else null end,
             'dailyNumber', o.daily_number,
             'source', case o.channel when 'masa' then 'Masa' when 'gel_al' then 'Gel-Al'
                         when 'trendyol' then 'Trendyol Go' when 'yemeksepeti' then 'Yemeksepeti' else 'Migros Yemek' end,
             'table', case when o.table_label ~ '^(Masa )?[0-9]+$' then regexp_replace(o.table_label, '^Masa ', '')::int else null end,
             'createdAt', o.opened_at, 'closed', (o.closed_at is not null or o.status = 'closed'), 'cancelled', o.cancelled,
             'status', o.status, 'totalCents', coalesce(o.total_kurus, 0),
             'paidCents', o.paid_kurus, 'dueCents', o.due_kurus) as j
      from day_orders o
  )
  select coalesce(jsonb_agg(j order by opened_at) filter (where not cancelled), '[]'::jsonb),
         coalesce(jsonb_agg(j order by opened_at) filter (where not cancelled and closed_at is null and status <> 'closed' and not table_released and channel in ('masa', 'gel_al')), '[]'::jsonb),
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


-- Pending requests were hidden after one day, yet still counted towards the 30
-- pending-request cap and same-device retries did not refresh requested_at.
-- Keep them visible to the same authorized approval RPC (no user data change).
create or replace function nohut_private.link_pending(p_restaurant_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'requestId', r.request_id, 'username', r.username, 'client', r.client,
      'role', case r.client when 'yonetici' then 'Yönetici' else 'Personel' end,
      'label', r.device_label, 'requestedAt', r.requested_at) order by r.requested_at), '[]'::jsonb)
    from nohut_private.cloud_link_requests r
   where r.restaurant_id = p_restaurant_id and r.state = 'pending'
$$;
revoke all on function nohut_private.link_pending(uuid) from public, anon, authenticated;

-- Read projection for an ADDITIONAL Windows PC (#107/#111): the same authorized
-- order history the primary holds, in the Windows state shape, for a bounded
-- business-day window. Identity only from the verified JWT; the caller must hold
-- `tables.view` AND `sales.view` for client 'windows'. No customer contact data,
-- no raw platform payloads. Never writes; returns the primary's source revision
-- so the client can show how stale the copy is.
begin;

create or replace function public.nohut_mirror_orders(p_device_id uuid, p_client text, p_from_day date, p_to_day date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  verdict text;
  rid uuid;
  menu jsonb := '[]'::jsonb;
  emps jsonb;
  orders_json jsonb;
  src_rev bigint;
begin
  if uid is null or sid is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if p_client <> 'windows' then return jsonb_build_object('status', 'client_not_allowed'); end if;
  if p_from_day is null or p_to_day is null or p_from_day > p_to_day or p_to_day - p_from_day > 62 then
    return jsonb_build_object('status', 'invalid_window');
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if not found then return jsonb_build_object('status', 'unknown_user'); end if;
  verdict := nohut_private.authorize(uid, sid, p_device_id, p_client, 'tables.view', u.permission_version);
  if verdict <> 'ok' then return jsonb_build_object('status', verdict); end if;
  verdict := nohut_private.authorize(uid, sid, p_device_id, p_client, 'sales.view', u.permission_version);
  if verdict <> 'ok' then return jsonb_build_object('status', verdict); end if;
  rid := u.restaurant_id;

  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'menu.view', u.permission_version) = 'ok' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', p.local_id, 'name', coalesce(v.display_name_tr, v.label_tr), 'category', coalesce(v.category_key, ''),
      'price', v.price_kurus / 100.0, 'active', v.active and not v.internal_only, 'soldOut', not v.available)
      order by v.category_key, coalesce(v.display_name_tr, v.label_tr)), '[]'::jsonb) into menu
      from nohut_private.products p
      join nohut_private.product_versions v
        on v.restaurant_id = p.restaurant_id and v.product_id = p.product_id and v.product_version_id = p.current_version_id
     where p.restaurant_id = rid and p.deleted_at is null and v.deleted_at is null and p.local_id is not null;
  end if;

  -- The Windows state identifies people by their local integer id.
  select coalesce(jsonb_agg(jsonb_build_object('id', s.local_id, 'name', e.display_name, 'active', e.active,
           'role', coalesce(s.local_role, 'Personel')) order by e.display_name), '[]'::jsonb) into emps
    from nohut_private.employees e
    join nohut_private.employee_source_ids s on s.restaurant_id = e.restaurant_id and s.employee_id = e.employee_id
   where e.restaurant_id = rid and e.deleted_at is null;

  select coalesce(jsonb_agg(jsonb_build_object(
      'id', case when o.local_order_id ~ '^[0-9]+$' then o.local_order_id::bigint else null end,
      'dailyNumber', o.daily_number, 'numberDay', o.number_day,
      'source', case o.channel when 'masa' then 'Masa' else 'Gel-Al' end,
      'table', case when t.label ~ '^[0-9]+$' then t.label::int when t.label ~ '^Masa [0-9]+$' then substring(t.label from 6)::int else null end,
      'createdAt', o.opened_at, 'closedAt', o.closed_at,
      'closed', o.status = 'closed', 'cancelled', o.cancelled, 'cancelReason', o.cancel_reason, 'cancelledAt', o.cancelled_at,
      'tableReleased', o.table_released,
      'serviceStatus', o.service_status, 'pickupChannel', o.pickup_channel,
      'customer', case when o.channel = 'gel_al' then jsonb_build_object('time', o.pickup_time) else null end,
      'serviceStartedAt', o.service_started_at, 'readyAt', o.ready_at, 'deliveredAt', o.delivered_at,
      'batches', coalesce((
        select jsonb_agg(jsonb_build_object('id', b.local_batch_id, 'createdAt', b.created_at, 'staff', b.staff_label_at_sale,
            'lines', coalesce((
              select jsonb_agg(jsonb_build_object('syncId', i.item_id, 'productId', i.source_product_local_id,
                  'name', i.sale_label, 'qty', i.qty, 'price', i.unit_price_kurus / 100.0, 'voided', i.voided, 'correction', i.correction)
                order by i.item_id)
                from nohut_private.order_items i
               where i.restaurant_id = b.restaurant_id and i.order_id = b.order_id and i.batch_id = b.batch_id and i.deleted_at is null), '[]'::jsonb))
            order by b.created_at, b.batch_id)
          from nohut_private.order_batches b
         where b.restaurant_id = o.restaurant_id and b.order_id = o.order_id and b.deleted_at is null), '[]'::jsonb),
      'payments', coalesce((
        select jsonb_agg(jsonb_build_object('syncId', p.payment_id,
            'method', case p.method when 'nakit' then 'Nakit' when 'kart' then 'Kart' else 'Platform' end,
            'amount', p.amount_kurus / 100.0, 'createdAt', p.recorded_at, 'by', p.actor_label, 'reversed', p.reversed,
            'refunds', coalesce((
              select jsonb_agg(jsonb_build_object('syncId', r.refund_id, 'amount', r.amount_kurus / 100.0, 'createdAt', r.recorded_at) order by r.recorded_at, r.refund_id)
                from nohut_private.payment_refunds r
               where r.restaurant_id = p.restaurant_id and r.order_id = p.order_id and r.payment_id = p.payment_id and r.deleted_at is null), '[]'::jsonb))
            order by p.recorded_at, p.payment_id)
          from nohut_private.payments p
         where p.restaurant_id = o.restaurant_id and p.order_id = o.order_id and p.deleted_at is null), '[]'::jsonb),
      'guestChecks', coalesce((
        select jsonb_agg(jsonb_build_object('id', g.local_id, 'name', g.label, 'balanceCents', g.balance_kurus) order by g.local_id)
          from nohut_private.guest_checks g
         where g.restaurant_id = o.restaurant_id and g.order_id = o.order_id and g.deleted_at is null), '[]'::jsonb)
    ) order by o.opened_at), '[]'::jsonb), coalesce(max(o.source_revision), 0)
    into orders_json, src_rev
    from nohut_private.orders o
    left join nohut_private.pos_tables t on t.restaurant_id = o.restaurant_id and t.table_id = o.table_id
   where o.restaurant_id = rid and o.deleted_at is null and o.channel in ('masa', 'gel_al')
     and (o.closed_at is null and o.status <> 'closed' and not o.cancelled and not o.table_released or o.business_day between p_from_day and p_to_day);

  return jsonb_build_object('status', 'ok', 'sourceRevision', src_rev,
    'window', jsonb_build_object('from', p_from_day, 'to', p_to_day),
    'state', jsonb_build_object('employees', emps, 'localMenu', menu, 'orders', orders_json));
end $$;
revoke all on function public.nohut_mirror_orders(uuid, text, date, date) from public, anon, authenticated, service_role;
grant execute on function public.nohut_mirror_orders(uuid, text, date, date) to authenticated;

commit;

