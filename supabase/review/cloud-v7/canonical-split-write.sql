-- REVIEW ONLY. No actual card charge, terminal API, public RPC or production migration.
-- Only a future trusted terminal/provider verifier may create evidence.
-- The fixture is not an evidence issuer; production grants are intentionally absent.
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
create function nohut_v7_review.canonical_split_session(
 p_device uuid,p_permission_version bigint,p_generation bigint,p_request uuid,
 p_order uuid,p_expected_version bigint,p_cash bigint,p_card bigint,p_received_kurus bigint,
 p_guest uuid,p_evidence uuid)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
 ctx record; gate nohut_v7_review.canonical_write_gate%rowtype;
 old nohut_v7_review.canonical_receipt%rowtype;
 o nohut_private.orders%rowtype;
 employee uuid; actor_label text; amount_paid numeric;
 revision bigint; at_time timestamptz; payment_id uuid; event_id uuid;
 card_payment_id uuid; cash_payment_id uuid; proof nohut_v7_review.card_evidence%rowtype;
 guest nohut_private.guest_checks%rowtype; guest_count bigint; amount_total bigint;
 payload jsonb; answer jsonb;
begin
 if p_request is null or p_order is null or p_expected_version is null or p_expected_version<1
    or p_cash is null or p_cash not between 0 and 1000000000000
    or p_card is null or p_card not between 0 and 1000000000000
    or p_cash+p_card not between 1 and 1000000000000
    or p_received_kurus is null or p_received_kurus not between p_cash and 1000000000000
    or (p_cash=0 and p_received_kurus<>0) or ((p_card>0) is distinct from (p_evidence is not null))
 then raise exception 'invalid_split' using errcode='22023'; end if;
 amount_total:=p_cash+p_card;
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
    'cash_kurus',p_cash,'card_kurus',p_card,'received_kurus',p_received_kurus,'guest_id',p_guest,'evidence_id',p_evidence);
 select * into old from nohut_v7_review.canonical_receipt r
   where r.tenant_id=ctx.tenant_id and r.request_id=p_request;
 if found then
   if old.actor_id<>ctx.actor_id or old.generation<>p_generation or old.operation<>'split_payment'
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
 if exists(select 1 from nohut_private.terminal_attempts x where x.restaurant_id=ctx.tenant_id and x.order_id=p_order)
 or exists(select 1 from nohut_private.combined_payment_members x where x.restaurant_id=ctx.tenant_id and x.order_id=p_order and x.deleted_at is null)
 or exists(select 1 from nohut_private.cash_sessions x where x.restaurant_id=ctx.tenant_id and x.closed_at is null and x.deleted_at is null)
 then raise exception 'unsupported_payment_context' using errcode='22023'; end if;
 select coalesce(sum(p.net_kurus),0) into amount_paid from nohut_private.payments p
  where p.restaurant_id=ctx.tenant_id and p.order_id=p_order and p.deleted_at is null;
 if o.total_kurus is null or amount_paid<>o.paid_kurus or o.paid_kurus>o.total_kurus
   or o.due_kurus<>o.total_kurus-o.paid_kurus
 then raise exception 'balance_reconciliation_required' using errcode='22023'; end if;
 if amount_total>o.due_kurus then raise exception 'overpayment' using errcode='22023'; end if;
 select count(*) into guest_count from nohut_private.guest_checks g where g.restaurant_id=ctx.tenant_id and g.order_id=p_order and g.deleted_at is null;
 if guest_count=0 then
   if p_guest is not null then raise exception 'unknown_guest' using errcode='22023'; end if;
 else
   -- Only fully allocated, directly attributed guest payments in this slice.
   -- Never guess how historical unmatched/allocated payments belong to guests.
   if p_guest is null then raise exception 'guest_required' using errcode='22023'; end if;
   if exists(select 1 from nohut_private.payment_guest_allocations a where a.restaurant_id=ctx.tenant_id and a.order_id=p_order and a.deleted_at is null)
   or exists(select 1 from nohut_private.payments p where p.restaurant_id=ctx.tenant_id and p.order_id=p_order and p.deleted_at is null and p.net_kurus>0
      and not exists(select 1 from nohut_private.guest_checks g where g.restaurant_id=p.restaurant_id and g.order_id=p.order_id and g.local_id=p.local_guest_id and g.deleted_at is null))
   or exists(select 1 from nohut_private.guest_checks g where g.restaurant_id=ctx.tenant_id and g.order_id=p_order and g.deleted_at is null
      and (g.allocated_kurus is null or g.paid_kurus is null or g.balance_kurus is null or g.local_id is null
       or g.allocated_kurus<g.paid_kurus or g.balance_kurus<>g.allocated_kurus-g.paid_kurus
       or g.allocated_kurus<>(select coalesce(sum(a.amount_kurus),0) from nohut_private.guest_allocations a where a.restaurant_id=g.restaurant_id and a.order_id=g.order_id and a.guest_id=g.guest_id and a.deleted_at is null)
       or g.paid_kurus<>(select coalesce(sum(p.net_kurus),0) from nohut_private.payments p where p.restaurant_id=g.restaurant_id and p.order_id=g.order_id and p.local_guest_id=g.local_id and p.deleted_at is null)))
   or (select coalesce(sum(g.allocated_kurus),0) from nohut_private.guest_checks g where g.restaurant_id=ctx.tenant_id and g.order_id=p_order and g.deleted_at is null)<>o.total_kurus
   or (select coalesce(sum(g.paid_kurus),0) from nohut_private.guest_checks g where g.restaurant_id=ctx.tenant_id and g.order_id=p_order and g.deleted_at is null)<>o.paid_kurus
   then raise exception 'guest_reconciliation_required' using errcode='22023'; end if;
   select * into guest from nohut_private.guest_checks g where g.restaurant_id=ctx.tenant_id and g.order_id=p_order and g.guest_id=p_guest and g.deleted_at is null for update;
   if not found or amount_total>guest.balance_kurus then raise exception 'guest_overpayment_or_unknown' using errcode='22023'; end if;
   if guest.source_revision>gate.last_revision then raise exception 'revision_baseline_stale' using errcode='40001'; end if;
 end if;
 if p_card>0 then
   select * into proof from nohut_v7_review.card_evidence e where e.tenant_id=ctx.tenant_id and e.evidence_id=p_evidence for update;
   if not found or proof.order_id<>p_order or proof.generation<>p_generation or proof.amount_kurus<>p_card
    or proof.expected_version<>p_expected_version or proof.guest_id is distinct from p_guest
    or proof.consumed_request is not null or proof.approved_at>clock_timestamp()
   then raise exception 'verified_card_evidence_required' using errcode='42501'; end if;
 end if;
 if exists(select 1 from nohut_v7_review.card_evidence e where e.tenant_id=ctx.tenant_id and e.order_id=p_order
    and e.consumed_request is null and e.evidence_id is distinct from p_evidence)
 then raise exception 'other_card_evidence_pending' using errcode='22023'; end if;
 if p_card>0 and exists(select 1 from nohut_private.payments p where p.restaurant_id=ctx.tenant_id
    and p.transaction_id=proof.transaction_id)
 then raise exception 'card_transaction_already_recorded' using errcode='23505'; end if;
 -- Synthetic gate is seeded with a verified baseline revision; refuse if
 -- a legacy checkpoint or current affected row is ahead of that baseline.
 if gate.last_revision<o.source_revision or exists(select 1 from nohut_private.sync_checkpoints c
  where c.restaurant_id=ctx.tenant_id and c.last_acked_revision>gate.last_revision)
 then raise exception 'revision_baseline_stale' using errcode='40001'; end if;
 revision:=gate.last_revision+1; at_time:=clock_timestamp();
 event_id:=gen_random_uuid();
 if p_cash>0 then
   cash_payment_id:=gen_random_uuid();
   insert into nohut_private.payments(restaurant_id,order_id,payment_id,method,
    amount_kurus,net_kurus,received_kurus,change_kurus,employee_id,actor_label,
    recorded_at,entity_version,source_revision,updated_at,reversed,local_guest_id)
   values(ctx.tenant_id,p_order,cash_payment_id,'nakit',p_cash,p_cash,p_received_kurus,p_received_kurus-p_cash,
    employee,actor_label,at_time,1,revision,at_time,false,guest.local_id);
 end if;
 if p_card>0 then
   card_payment_id:=gen_random_uuid();
   insert into nohut_private.payments(restaurant_id,order_id,payment_id,method,
    amount_kurus,net_kurus,employee_id,actor_label,recorded_at,entity_version,source_revision,updated_at,reversed,local_guest_id,transaction_id)
   values(ctx.tenant_id,p_order,card_payment_id,'kart',p_card,p_card,employee,actor_label,
    at_time,1,revision,at_time,false,guest.local_id,proof.transaction_id);
   update nohut_v7_review.card_evidence e set consumed_request=p_request,consumed_payment=card_payment_id
    where e.tenant_id=ctx.tenant_id and e.evidence_id=p_evidence;
 end if;
 if guest_count>0 then
   update nohut_private.guest_checks g set paid_kurus=g.paid_kurus+amount_total,
     balance_kurus=g.balance_kurus-amount_total,entity_version=g.entity_version+1,source_revision=revision,updated_at=at_time
   where g.restaurant_id=ctx.tenant_id and g.order_id=p_order and g.guest_id=p_guest;
 end if;
 update nohut_private.orders x set paid_kurus=o.paid_kurus+amount_total,
   due_kurus=o.due_kurus-amount_total,entity_version=o.entity_version+1,
   source_revision=revision,updated_at=at_time
 where x.restaurant_id=ctx.tenant_id and x.order_id=p_order returning * into o;
 insert into nohut_private.order_events(restaurant_id,order_id,event_id,message,
  entity_version,source_revision,updated_at)
 values(ctx.tenant_id,p_order,event_id,'Ödeme · Cloud',1,revision,at_time);
 answer:=jsonb_build_object('status','confirmed','request_id',p_request,
  'cash_payment_id',cash_payment_id,'card_payment_id',card_payment_id,'order_id',p_order,'version',o.entity_version,
  'total_kurus',o.total_kurus,'paid_kurus',o.paid_kurus,'due_kurus',o.due_kurus,
  'change_kurus',p_received_kurus-p_cash,'source_revision',revision);
 insert into nohut_v7_review.canonical_receipt(tenant_id,request_id,actor_id,generation,operation,payload,result)
 values(ctx.tenant_id,p_request,ctx.actor_id,p_generation,'split_payment',payload,answer);
 update nohut_v7_review.canonical_write_gate g set last_revision=revision where g.tenant_id=ctx.tenant_id;
 return answer;
end $$;
revoke all on function nohut_v7_review.canonical_split_session(uuid,bigint,bigint,uuid,uuid,bigint,bigint,bigint,bigint,uuid,uuid)
 from public,anon,authenticated,service_role;
