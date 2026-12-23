-- A payment taken on a phone while Nohut POS is off waits for it (owner
-- 2026-12-23: "personnel need to do all without waiting for the pos kasa").
-- Before, it expired after 15 minutes: a card payment of 22 Dec 23:35 was
-- lost. The order's total/paid/due precondition still decides on the POS, so
-- a payment is never recorded twice or on a changed bill. A discount changes
-- the bill itself and keeps the short time.
begin;
create or replace function nohut_private.waits_for_pos(p_action text) returns boolean
language sql immutable parallel safe set search_path = '' as $$
  select coalesce(p_action in ('work_save', 'work_void', 'plan_save', 'plan_cancel', 'plan_copy_week', 'week_submit', 'profile_name', 'pay_received',
    'record_payment', 'close_order'), false)
$$;
alter table nohut_private.commands drop constraint commands_check;
alter table nohut_private.commands add constraint commands_check check (
  expires_at > issued_at and expires_at <= issued_at + case
    when envelope->>'action_type' in ('work_save', 'work_void', 'plan_save', 'plan_cancel', 'plan_copy_week', 'week_submit', 'profile_name', 'pay_received',
      'record_payment', 'close_order')
      then interval '7 days' else interval '15 minutes' end);

-- Payments and Kapat of open orders that the cloud orders do not show yet,
-- and those Nohut POS refused in the last day.
create function nohut_private.waiting_orders(p_restaurant uuid) returns jsonb
language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'requestId', w.request_id, 'orderId', (w.p->>'orderId')::bigint, 'action', w.p->>'action',
      'amountCents', (w.p->>'amountCents')::bigint, 'method', case when w.p->>'action' = 'payMixed' then 'Karışık' else w.p->>'method' end,
      'guestId', (w.p->>'guestId')::bigint, 'by', w.by, 'issuedAt', w.issued_at,
      'state', case when w.waits then 'waiting' else 'refused' end, 'message', w.message) order by w.issued_at), '[]'::jsonb)
    from (select c.request_id, c.issued_at, c.envelope->'payload' as p, c.result->>'message' as message,
                 (select e.display_name from nohut_private.employee_source_ids i
                    join nohut_private.employees e on e.restaurant_id = i.restaurant_id and e.employee_id = i.employee_id
                   where i.restaurant_id = c.restaurant_id and i.local_id::text = c.envelope->'actor'->>'employee_id' limit 1) as by,
                 c.state in ('pending', 'processing') and c.expires_at > now()
                   or c.state = 'confirmed' and nohut_private.not_uploaded(c.restaurant_id, c.authority_epoch, c.result) as waits,
                 c.state
            from nohut_private.commands c
           where c.restaurant_id = p_restaurant and c.issued_at > now() - interval '8 days'
             and c.envelope->>'action_type' in ('record_payment', 'close_order')
             and c.envelope->'payload'->>'action' <> 'discount'
             and jsonb_typeof(c.envelope->'payload'->'orderId') = 'number'
             and exists (select 1 from nohut_private.authority_epochs a where a.restaurant_id = c.restaurant_id
               and a.authority_epoch = c.authority_epoch and a.retired_at is null)
           order by c.issued_at desc limit 200) w
   where w.waits or w.state in ('expired', 'pending', 'processing')
      or w.state in ('rejected', 'conflict', 'reconciliation_required') and w.issued_at > now() - interval '1 day'
$$;
revoke all on function nohut_private.waiting_orders(uuid) from public, anon, authenticated, service_role;

do $$
declare
  patch record;
  def text;
begin
  for patch in select * from (values
    ('nohut_private.enqueue_command(uuid,uuid,uuid,text,bigint,uuid,text,text)', 'elsif nohut_private.waits_for_pos(p_action) then',
      'elsif nohut_private.waits_for_pos(p_action) and sub_action is distinct from ''discount'' then'),
    -- Signed out or renewed since: still the same person with the same right.
    ('nohut_private.command_still_authorized(uuid,jsonb)', 'p_env->>''operation'' = ''shifts.self''',
      'p_env->>''operation'' in (''shifts.self'', ''payments.take'', ''orders.release'')'),
    ('nohut_private.command_still_authorized(uuid,jsonb)', 'k.operation_id=''shifts.self''', 'k.operation_id=p_env->>''operation'''),
    ('public.nohut_staff_state(uuid,text)', '''orders'', orders_json,', '''orders'', orders_json, ''waitingOrders'', nohut_private.waiting_orders(rid),')
  ) v(fn, a, b) loop
    def := pg_get_functiondef(patch.fn::regprocedure);
    if (length(def) - length(replace(def, patch.a, ''))) / length(patch.a) <> 1 then
      raise exception '%: anchor not found once: %', patch.fn, patch.a;
    end if;
    execute replace(def, patch.a, patch.b);
  end loop;
end $$;
commit;
