-- Read projection for an ADDITIONAL Windows PC (#107/#111): the same authorized
-- order history the primary holds, in the Windows state shape, for a bounded
-- business-day window. Identity only from the verified JWT; the caller must hold
-- `tables.view` AND `sales.view` for client 'windows'. No customer contact data,
-- no raw platform payloads. Never writes; returns the primary's source revision
-- so the client can show how stale the copy is.
begin;

create function public.nohut_mirror_orders(p_device_id uuid, p_client text, p_from_day date, p_to_day date)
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
     and (o.closed_at is null and not o.cancelled or o.business_day between p_from_day and p_to_day);

  return jsonb_build_object('status', 'ok', 'sourceRevision', src_rev,
    'window', jsonb_build_object('from', p_from_day, 'to', p_to_day),
    'state', jsonb_build_object('employees', emps, 'localMenu', menu, 'orders', orders_json));
end $$;
revoke all on function public.nohut_mirror_orders(uuid, text, date, date) from public, anon, authenticated, service_role;
grant execute on function public.nohut_mirror_orders(uuid, text, date, date) to authenticated;

commit;
