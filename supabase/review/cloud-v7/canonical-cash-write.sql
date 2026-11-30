-- REVIEW ONLY: disposable database, no runtime grants or production migration.
-- First canonical write slice: cash payment on an ordinary open local order.
-- Historical order and payment IDs are preserved; never edit old payments.
create table nohut_v7_review.canonical_write_gate(
 tenant_id uuid primary key references nohut_v7_review.tenant,
 generation bigint not null check(generation>0),
 enabled boolean not null default false,
 last_revision bigint not null check(last_revision>=0)
);
create table nohut_v7_review.canonical_receipt(
 tenant_id uuid not null references nohut_v7_review.tenant,
 request_id uuid not null,
 actor_id uuid not null references nohut_private.app_users,
 generation bigint not null,
 operation text not null,
 payload jsonb not null,
 result jsonb not null,
 created_at timestamptz not null default now(),
 primary key(tenant_id,request_id)
);
revoke all on nohut_v7_review.canonical_write_gate,nohut_v7_review.canonical_receipt
 from public,anon,authenticated,service_role;

create table nohut_v7_review.card_evidence(
 tenant_id uuid not null references nohut_v7_review.tenant,
 evidence_id uuid not null,
 order_id uuid not null,
 generation bigint not null check(generation>0),
 expected_version bigint not null check(expected_version>0),
 guest_id uuid,
 amount_kurus bigint not null check(amount_kurus>0),
 transaction_id text not null check(length(transaction_id) between 1 and 200),
 approved_at timestamptz not null,
 consumed_request uuid,
 consumed_payment uuid,
 primary key(tenant_id,evidence_id),
 unique(tenant_id,transaction_id),
 foreign key(tenant_id,order_id) references nohut_private.orders(restaurant_id,order_id),
 check((consumed_request is null)=(consumed_payment is null))
);
revoke all on nohut_v7_review.card_evidence from public,anon,authenticated,service_role;

create function nohut_v7_review.canonical_cash_session(
 p_device uuid,p_permission_version bigint,p_generation bigint,p_request uuid,
 p_order uuid,p_expected_version bigint,p_amount_kurus bigint,p_received_kurus bigint)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
 ctx record; gate nohut_v7_review.canonical_write_gate%rowtype;
 old nohut_v7_review.canonical_receipt%rowtype;
 o nohut_private.orders%rowtype;
 employee uuid; actor_label text; amount_paid numeric;
 revision bigint; at_time timestamptz; payment_id uuid; event_id uuid;
 payload jsonb; answer jsonb;
begin
 if p_request is null or p_order is null or p_expected_version is null or p_expected_version<1
    or p_amount_kurus is null or p_amount_kurus not between 1 and 1000000000000
    or p_received_kurus is null or p_received_kurus not between p_amount_kurus and 1000000000000
 then raise exception 'invalid_cash' using errcode='22023'; end if;
 select * into strict ctx from nohut_v7_review.session_context(
   p_device,p_permission_version,p_generation,'payments.take');
 select * into gate from nohut_v7_review.canonical_write_gate g
   where g.tenant_id=ctx.tenant_id for update;
 if not found or not gate.enabled or gate.generation is distinct from p_generation
 then raise exception 'canonical_writes_disabled' using errcode='42501'; end if;
 -- Review interlock only, not the complete production cutover protocol.
 -- Parent lock prevents concurrent insertion of a new FK-linked epoch
 -- during this transaction. Lock existing epochs before checking retirement.
 perform 1 from nohut_private.restaurants r where r.restaurant_id=ctx.tenant_id for update;
 perform 1 from nohut_private.authority_epochs e where e.restaurant_id=ctx.tenant_id for update;
 if exists(select 1 from nohut_private.authority_epochs e
    where e.restaurant_id=ctx.tenant_id and e.retired_at is null)
 then raise exception 'legacy_authority_active' using errcode='42501'; end if;
 payload:=jsonb_build_object('order_id',p_order,'expected_version',p_expected_version,
    'amount_kurus',p_amount_kurus,'received_kurus',p_received_kurus);
 select * into old from nohut_v7_review.canonical_receipt r
   where r.tenant_id=ctx.tenant_id and r.request_id=p_request;
 if found then
   if old.actor_id<>ctx.actor_id or old.generation<>p_generation or old.operation<>'cash_payment'
      or old.payload<>payload then raise exception 'request_conflict' using errcode='23505'; end if;
   return old.result;
 end if;
 -- A linked employee is mandatory; no caller-supplied identity or invented label.
 select e.employee_id,e.display_name into employee,actor_label
 from nohut_private.app_users u join nohut_private.employee_source_ids m
  on m.restaurant_id=u.restaurant_id and m.local_id=u.pos_employee_id
 join nohut_private.employees e on e.restaurant_id=m.restaurant_id and e.employee_id=m.employee_id
 where u.user_id=ctx.actor_id and u.restaurant_id=ctx.tenant_id
  and u.active and e.active and e.deleted_at is null for share of m,e;
 if not found then raise exception 'employee_not_linked' using errcode='42501'; end if;
 select * into o from nohut_private.orders x where x.restaurant_id=ctx.tenant_id
  and x.order_id=p_order for update;
 if not found then raise exception 'unknown_order' using errcode='22023'; end if;
 if o.entity_version<>p_expected_version then raise exception 'stale_version' using errcode='40001'; end if;
 if o.channel not in ('masa','gel_al') or o.status<>'open' or o.deleted_at is not null
    or o.closed_at is not null or o.cancelled or o.table_released
 then raise exception 'order_not_payable' using errcode='22023'; end if;
 -- Conservatively deny workflows not yet ported, rather than bypass
 -- guest allocation, terminal ambiguity, or cash-session bookkeeping.
 if exists(select 1 from nohut_v7_review.card_evidence e where e.tenant_id=ctx.tenant_id and e.order_id=p_order and e.consumed_request is null)
 or exists(select 1 from nohut_private.guest_checks x where x.restaurant_id=ctx.tenant_id and x.order_id=p_order and x.deleted_at is null)
 or exists(select 1 from nohut_private.terminal_attempts x where x.restaurant_id=ctx.tenant_id and x.order_id=p_order)
 or exists(select 1 from nohut_private.combined_payment_members x where x.restaurant_id=ctx.tenant_id and x.order_id=p_order and x.deleted_at is null)
 or exists(select 1 from nohut_private.cash_sessions x where x.restaurant_id=ctx.tenant_id and x.closed_at is null and x.deleted_at is null)
 then raise exception 'unsupported_payment_context' using errcode='22023'; end if;
 select coalesce(sum(p.net_kurus),0) into amount_paid from nohut_private.payments p
  where p.restaurant_id=ctx.tenant_id and p.order_id=p_order and p.deleted_at is null;
 if o.total_kurus is null or amount_paid<>o.paid_kurus or o.paid_kurus>o.total_kurus
   or o.due_kurus<>o.total_kurus-o.paid_kurus
 then raise exception 'balance_reconciliation_required' using errcode='22023'; end if;
 if p_amount_kurus>o.due_kurus then raise exception 'overpayment' using errcode='22023'; end if;
 -- Synthetic gate is seeded with a verified baseline revision; refuse if
 -- a legacy checkpoint or current affected row is ahead of that baseline.
 if gate.last_revision<o.source_revision or exists(select 1 from nohut_private.sync_checkpoints c
  where c.restaurant_id=ctx.tenant_id and c.last_acked_revision>gate.last_revision)
 then raise exception 'revision_baseline_stale' using errcode='40001'; end if;
 revision:=gate.last_revision+1; at_time:=clock_timestamp();
 payment_id:=gen_random_uuid(); event_id:=gen_random_uuid();
 insert into nohut_private.payments(restaurant_id,order_id,payment_id,method,
   amount_kurus,net_kurus,received_kurus,change_kurus,employee_id,actor_label,
   recorded_at,entity_version,source_revision,updated_at,reversed)
 values(ctx.tenant_id,p_order,payment_id,'nakit',p_amount_kurus,p_amount_kurus,
   p_received_kurus,p_received_kurus-p_amount_kurus,employee,actor_label,
   at_time,1,revision,at_time,false);
 update nohut_private.orders x set paid_kurus=o.paid_kurus+p_amount_kurus,
   due_kurus=o.due_kurus-p_amount_kurus,entity_version=o.entity_version+1,
   source_revision=revision,updated_at=at_time
 where x.restaurant_id=ctx.tenant_id and x.order_id=p_order returning * into o;
 insert into nohut_private.order_events(restaurant_id,order_id,event_id,message,
  entity_version,source_revision,updated_at)
 values(ctx.tenant_id,p_order,event_id,'Nakit ödeme · Cloud',1,revision,at_time);
 answer:=jsonb_build_object('status','confirmed','request_id',p_request,
  'payment_id',payment_id,'order_id',p_order,'version',o.entity_version,
  'total_kurus',o.total_kurus,'paid_kurus',o.paid_kurus,'due_kurus',o.due_kurus,
  'change_kurus',p_received_kurus-p_amount_kurus,'source_revision',revision);
 insert into nohut_v7_review.canonical_receipt(tenant_id,request_id,actor_id,generation,operation,payload,result)
 values(ctx.tenant_id,p_request,ctx.actor_id,p_generation,'cash_payment',payload,answer);
 update nohut_v7_review.canonical_write_gate g set last_revision=revision where g.tenant_id=ctx.tenant_id;
 return answer;
end $$;
revoke all on function nohut_v7_review.canonical_cash_session(uuid,bigint,bigint,uuid,uuid,bigint,bigint,bigint)
 from public,anon,authenticated,service_role;
