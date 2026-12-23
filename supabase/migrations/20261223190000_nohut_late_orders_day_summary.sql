-- Owner 2026-12-23:
-- 1. an order nobody delivered or paid within 20 minutes alerts the phones;
-- 2. a new order (or added products) sent while Nohut POS is off waits for it
--    up to 7 days, like payments do, and every phone sees it waiting;
-- 3. the end-of-day alert of the Yönetici carries the figures of the day.
begin;

-- When Nohut POS answered. Null for the commands of before.
alter table nohut_private.commands add column answered_at timestamptz;
create function nohut_private.command_answered() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.answered_at := now();
  return new;
end $$;
revoke all on function nohut_private.command_answered() from public, anon, authenticated, service_role;
create trigger command_answered before update of state on nohut_private.commands
  for each row when (old.state in ('pending', 'processing') and new.state not in ('pending', 'processing'))
  execute function nohut_private.command_answered();

create or replace function nohut_private.waits_for_pos(p_action text) returns boolean
language sql immutable parallel safe set search_path = '' as $$
  select coalesce(p_action in ('work_save', 'work_void', 'plan_save', 'plan_cancel', 'plan_copy_week', 'week_submit', 'profile_name', 'pay_received',
    'record_payment', 'close_order', 'create_order', 'add_order_items'), false)
$$;
alter table nohut_private.commands drop constraint commands_check;
alter table nohut_private.commands add constraint commands_check check (
  expires_at > issued_at and expires_at <= issued_at + case
    when envelope->>'action_type' in ('work_save', 'work_void', 'plan_save', 'plan_cancel', 'plan_copy_week', 'week_submit', 'profile_name', 'pay_received',
      'record_payment', 'close_order', 'create_order', 'add_order_items')
      then interval '7 days' else interval '15 minutes' end);

-- New orders and added products that the cloud orders do not show yet, and
-- those Nohut POS refused later. A refusal within two minutes was already told
-- to the person who was sending it.
create function nohut_private.waiting_new_orders(p_restaurant uuid) returns jsonb
language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'requestId', w.request_id, 'action', case w.type when 'create_order' then 'create' else 'add' end,
      'orderId', (w.p->>'orderId')::bigint, 'source', w.p->>'source', 'table', (w.p->>'table')::int,
      'pickupChannel', w.p->>'pickupChannel', 'serviceMode', w.p->>'serviceMode', 'customerName', w.p->'customer'->>'name',
      'lines', w.p->'lines', 'by', w.by, 'issuedAt', w.issued_at,
      'state', case when w.waits then 'waiting' else 'refused' end, 'message', w.message) order by w.issued_at), '[]'::jsonb)
    from (select c.request_id, c.issued_at, c.answered_at, c.envelope->>'action_type' as type, c.envelope->'payload' as p,
                 c.result->>'message' as message, c.state,
                 (select e.display_name from nohut_private.employee_source_ids i
                    join nohut_private.employees e on e.restaurant_id = i.restaurant_id and e.employee_id = i.employee_id
                   where i.restaurant_id = c.restaurant_id and i.local_id::text = c.envelope->'actor'->>'employee_id' limit 1) as by,
                 c.state in ('pending', 'processing') and c.expires_at > now()
                   or c.state = 'confirmed' and nohut_private.not_uploaded(c.restaurant_id, c.authority_epoch, c.result) as waits
            from nohut_private.commands c
           where c.restaurant_id = p_restaurant and c.issued_at > now() - interval '8 days'
             and c.envelope->>'action_type' in ('create_order', 'add_order_items')
             and exists (select 1 from nohut_private.authority_epochs a where a.restaurant_id = c.restaurant_id
               and a.authority_epoch = c.authority_epoch and a.retired_at is null)
           order by c.issued_at desc limit 200) w
   where w.waits
      or w.state in ('expired', 'rejected', 'conflict', 'reconciliation_required')
         and w.answered_at > now() - interval '1 day' and w.answered_at > w.issued_at + interval '2 minutes'
$$;
revoke all on function nohut_private.waiting_new_orders(uuid) from public, anon, authenticated, service_role;

-- Masa and Gel-Al that nobody delivered or paid. New products start the clock
-- again (service_started_at), so they can alert once more.
create function nohut_private.late_orders(p_now timestamptz default now()) returns integer
language plpgsql set search_path = '' as $$
declare
  r record;
  sent integer := 0;
begin
  for r in
    select o.restaurant_id, o.local_order_id, o.channel, o.daily_number, o.due_kurus, t.label,
           coalesce(o.service_started_at, o.opened_at) as since,
           (select string_agg(i.qty || '× ' || i.sale_label, ', ' order by i.item_id) from nohut_private.order_items i
             where i.restaurant_id = o.restaurant_id and i.order_id = o.order_id and i.deleted_at is null and not i.voided and not i.correction) as items
      from nohut_private.orders o
      left join nohut_private.pos_tables t on t.restaurant_id = o.restaurant_id and t.table_id = o.table_id
     where o.channel in ('masa', 'gel_al') and o.deleted_at is null and o.closed_at is null and o.status <> 'closed'
       and not o.cancelled and not o.table_released and o.delivered_at is null and o.due_kurus > 0
       and coalesce(o.service_started_at, o.opened_at) between p_now - interval '3 hours' and p_now - interval '20 minutes'
       -- Paid or closed on a phone, Nohut POS has not written it yet.
       and not exists (select 1 from nohut_private.commands c
         where c.restaurant_id = o.restaurant_id and c.issued_at > o.opened_at and c.state in ('pending', 'processing')
           and c.envelope->>'action_type' in ('record_payment', 'close_order', 'mark_delivered')
           and c.envelope->'payload'->>'orderId' = o.local_order_id)
  loop
    if nohut_private.notify_app(r.restaurant_id, 'late:' || r.local_order_id || ':' || extract(epoch from r.since)::bigint,
      'order.late', 'warning', 'tables.view', array['personel', 'yonetici'], null,
      'Sipariş gecikti · ' || case when r.channel = 'masa' then 'Masa ' || regexp_replace(coalesce(r.label, '—'), '^Masa ', '')
        else 'Gel-Al #' || coalesce(r.daily_number::text, r.local_order_id) end,
      floor(extract(epoch from p_now - r.since) / 60)::int || ' dk · ' || nohut_private.tl(r.due_kurus)
        || coalesce(E'\n' || left(r.items, 300), ''), p_now)
    then sent := sent + 1; end if;
  end loop;
  return sent;
end $$;
revoke all on function nohut_private.late_orders(timestamptz) from public, anon, authenticated, service_role;

-- The same rules as the Gün Sonu Raporu of Nohut POS (daily_report.dart):
-- sales = Masa + Gel-Al + delivered online orders; money = net payments
-- received on the day.
create function nohut_private.day_summary(p_restaurant uuid, p_day date) returns text
language sql stable set search_path = '' as $$
  with o as (
    select o.* from nohut_private.orders o
     where o.restaurant_id = p_restaurant and o.business_day = p_day and o.deleted_at is null and not o.cancelled
       and (o.channel in ('masa', 'gel_al') or o.status = 'Delivered')
  ), s as (
    select coalesce(sum(total_kurus), 0)::bigint as total, count(*) as n,
           coalesce(sum(total_kurus) filter (where channel not in ('masa', 'gel_al')), 0)::bigint as online,
           count(*) filter (where channel not in ('masa', 'gel_al')) as online_n,
           coalesce(sum(due_kurus) filter (where channel in ('masa', 'gel_al')), 0)::bigint as due,
           count(*) filter (where channel in ('masa', 'gel_al') and due_kurus > 0) as due_n
      from o
  ), p as (
    select coalesce(sum(net_kurus) filter (where method = 'nakit'), 0)::bigint as cash,
           coalesce(sum(net_kurus) filter (where method = 'kart'), 0)::bigint as card
      from nohut_private.payments
     where restaurant_id = p_restaurant and deleted_at is null and not reversed
       and (recorded_at at time zone 'Europe/Istanbul')::date = p_day
  )
  select 'Satış ' || nohut_private.tl(s.total) || ' · ' || s.n || ' sipariş'
      || E'\nNakit ' || nohut_private.tl(p.cash) || E'\nKart ' || nohut_private.tl(p.card)
      || case when s.online_n > 0 then E'\nOnline ' || nohut_private.tl(s.online) || ' · ' || s.online_n || ' sipariş' else '' end
      || case when s.due_n > 0 then E'\nÖdenmemiş ' || nohut_private.tl(s.due) || ' · ' || s.due_n || ' sipariş' else E'\nÖdenmemiş sipariş yok' end
    from s, p
$$;
revoke all on function nohut_private.day_summary(uuid, date) from public, anon, authenticated, service_role;

-- Nohut POS announces the end of the day at the closing time, without
-- figures. The cloud writes them in, again whenever the POS sends it again.
create function nohut_private.fill_day_summary() returns trigger
language plpgsql set search_path = '' as $$
declare
  d date := substr(new.notification_id, 7)::date;
begin
  new.title := 'Gün sonu özeti · ' || nohut_private.day_text(d);
  new.body := nohut_private.day_summary(new.restaurant_id, d);
  return new;
end $$;
revoke all on function nohut_private.fill_day_summary() from public, anon, authenticated, service_role;
create trigger fill_day_summary before insert or update on nohut_private.cloud_notifications
  for each row when (new.category = 'report.daily' and new.notification_id ~ '^daily:\d{4}-\d{2}-\d{2}$')
  execute function nohut_private.fill_day_summary();

-- Nohut POS was off at the closing time: the cloud sends it at 23:45.
create function nohut_private.late_day_summary(p_now timestamptz default now()) returns integer
language plpgsql set search_path = '' as $$
declare
  ist timestamp := p_now at time zone 'Europe/Istanbul';
  r record;
  sent integer := 0;
begin
  if ist::time < '23:45' then return 0; end if;
  for r in select distinct o.restaurant_id from nohut_private.orders o
    where o.business_day = ist::date and o.deleted_at is null and not o.cancelled
  loop
    if nohut_private.notify_app(r.restaurant_id, 'daily:' || ist::date, 'report.daily', 'info', 'sales.view',
      array['windows', 'yonetici'], null, 'Gün sonu', '', p_now) then sent := sent + 1; end if;
  end loop;
  return sent;
end $$;
revoke all on function nohut_private.late_day_summary(timestamptz) from public, anon, authenticated, service_role;

do $$
declare
  patch record;
  def text;
begin
  for patch in select * from (values
    ('nohut_private.command_still_authorized(uuid,jsonb)', 'in (''shifts.self'', ''payments.take'', ''orders.release'')',
      'in (''shifts.self'', ''payments.take'', ''orders.release'', ''orders.create'')'),
    ('nohut_private.staff_reminders(timestamptz)', E'  return sent;\nend',
      E'  return sent + nohut_private.late_orders(p_now) + nohut_private.late_day_summary(p_now);\nend'),
    ('public.nohut_staff_state(uuid,text)', 'nohut_private.waiting_orders(rid)', 'nohut_private.waiting_orders(rid) || nohut_private.waiting_new_orders(rid)')
  ) v(fn, a, b) loop
    def := pg_get_functiondef(patch.fn::regprocedure);
    if (length(def) - length(replace(def, patch.a, ''))) / length(patch.a) <> 1 then
      raise exception '%: anchor not found once: %', patch.fn, patch.a;
    end if;
    execute replace(def, patch.a, patch.b);
  end loop;
end $$;
commit;
