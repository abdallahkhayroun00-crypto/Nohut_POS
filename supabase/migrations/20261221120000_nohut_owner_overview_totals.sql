-- Owner 2026-12-21: Genel Bakış cards in the cloud app (PWA + APK), same as
-- the Windows POS: "Bu Ay" (1st of the month to the selected day, paid local
-- orders + delivered platform orders) and "Açık Hesaplar" (every open Gel-Al
-- balance, any day). Read-only and additive: a new function, nothing changed
-- or dropped. Same authorisation as nohut_owner_overview ('dashboard.view').

create or replace function public.nohut_owner_overview_totals(
  p_device_id uuid, p_client text, p_day date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  verdict text;
  rid uuid;
  d date;
  m_from date;
  month_cents bigint; month_orders int;
  open_cents bigint; open_orders int;
begin
  if uid is null or sid is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if not found then return jsonb_build_object('status', 'unknown_user'); end if;
  verdict := nohut_private.authorize(uid, sid, p_device_id, p_client, 'dashboard.view', u.permission_version);
  if verdict <> 'ok' then return jsonb_build_object('status', verdict); end if;
  rid := u.restaurant_id;
  d := coalesce(p_day, (now() at time zone 'Europe/Istanbul')::date);
  m_from := date_trunc('month', d)::date;

  -- Masa / Gel-Al count only what was paid; platforms only when delivered.
  select coalesce(sum(case when o.channel in ('masa', 'gel_al') then coalesce(o.paid_kurus, 0)
                           else coalesce(o.total_kurus, 0) end), 0),
         count(*)::int
    into month_cents, month_orders
    from nohut_private.orders o
   where o.restaurant_id = rid and o.deleted_at is null and not o.cancelled
     and o.business_day between m_from and d
     and (o.channel in ('masa', 'gel_al') or o.status = 'Delivered');

  select coalesce(sum(o.due_kurus), 0), count(*)::int
    into open_cents, open_orders
    from nohut_private.orders o
   where o.restaurant_id = rid and o.deleted_at is null and not o.cancelled
     and o.channel = 'gel_al' and coalesce(o.due_kurus, 0) > 0;

  return jsonb_build_object('status', 'ok', 'totals', jsonb_build_object(
    'day', d, 'monthFrom', m_from,
    'monthCents', month_cents, 'monthOrders', month_orders,
    'openAccountCents', open_cents, 'openAccountOrders', open_orders));
end $function$;

revoke all on function public.nohut_owner_overview_totals(uuid, text, date) from public, anon;
grant execute on function public.nohut_owner_overview_totals(uuid, text, date) to authenticated;
