-- Authorised read projection for the Personel / Yönetici apps (StaffState).
-- Identity comes ONLY from the verified JWT; the caller must hold `tables.view`
-- for THIS client; the menu needs `menu.view`. Nothing is returned for revoked,
-- inactive or unauthorised sessions. Customer phone/name are never included here
-- (they need `pickup.contact.view` and a separate projection).
begin;

create function public.nohut_staff_state(p_device_id uuid, p_client text)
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

  select coalesce(jsonb_agg(jsonb_build_object('id', coalesce(e.employee_id::text, ''), 'name', e.display_name, 'active', e.active)
           order by e.display_name), '[]'::jsonb) into emps
    from nohut_private.employees e where e.restaurant_id = rid and e.deleted_at is null;

  select coalesce(jsonb_agg(jsonb_build_object(
      'id', case when o.local_order_id ~ '^[0-9]+$' then o.local_order_id::bigint else null end,
      'dailyNumber', o.daily_number,
      'numberDay', o.number_day,
      'source', case o.channel when 'masa' then 'Masa' else 'Gel-Al' end,
      'table', case when t.label ~ '^[0-9]+$' then t.label::int else null end,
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
   where o.restaurant_id = rid and o.deleted_at is null and o.closed_at is null and not o.cancelled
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
