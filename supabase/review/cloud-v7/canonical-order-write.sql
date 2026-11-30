-- REVIEW ONLY, disposable CI. No public API, no production changes.
-- Canonical table lifecycle using the same receipt namespace and revision
-- gate as canonical_cash_session. Single catalog line per open/add request.
create function nohut_v7_review.canonical_order_session(
 p_device uuid,p_permission_version bigint,p_generation bigint,p_request uuid,
 p_operation text,p_payload jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
 ctx record; gate nohut_v7_review.canonical_write_gate%rowtype;
 old nohut_v7_review.canonical_receipt%rowtype; o nohut_private.orders%rowtype;
 product nohut_private.products%rowtype; pv nohut_private.product_versions%rowtype;
 permission text; allowed text[]; keys text[]; employee uuid; actor_label text;
 oid uuid; target_table uuid; pid uuid; vid uuid; batch uuid; item uuid;
 expected bigint; qty integer; revision bigint; batch_number bigint;
 local_number numeric; daily_no integer; at_time timestamptz; day date;
 total numeric; net numeric; answer jsonb;
begin
 permission:=case p_operation when 'open_table' then 'orders.create' when 'add_line' then 'orders.edit'
  when 'move_table' then 'orders.move' when 'close_table' then 'orders.release' else null end;
 if permission is null or p_request is null or jsonb_typeof(p_payload) is distinct from 'object'
 or octet_length(p_payload::text)>4096 then raise exception 'invalid_command' using errcode='22023'; end if;
 allowed:=case p_operation when 'open_table' then array['table_id','product_id','product_version_id','qty']
 when 'add_line' then array['order_id','expected_version','product_id','product_version_id','qty']
 when 'move_table' then array['order_id','expected_version','table_id']
 when 'close_table' then array['order_id','expected_version'] end;
 select array_agg(k) into keys from jsonb_object_keys(p_payload) k;
 if cardinality(keys) is distinct from cardinality(allowed) or not(keys <@ allowed)
 then raise exception 'invalid_fields' using errcode='22023'; end if;
 select * into strict ctx from nohut_v7_review.session_context(p_device,p_permission_version,p_generation,permission);
 select * into gate from nohut_v7_review.canonical_write_gate g where g.tenant_id=ctx.tenant_id for update;
 if not found or not gate.enabled or gate.generation is distinct from p_generation
 then raise exception 'canonical_writes_disabled' using errcode='42501'; end if;
 perform 1 from nohut_private.restaurants r where r.restaurant_id=ctx.tenant_id for update;
 perform 1 from nohut_private.authority_epochs e where e.restaurant_id=ctx.tenant_id for update;
 if exists(select 1 from nohut_private.authority_epochs e where e.restaurant_id=ctx.tenant_id and e.retired_at is null)
 then raise exception 'legacy_authority_active' using errcode='42501'; end if;
 select * into old from nohut_v7_review.canonical_receipt r where r.tenant_id=ctx.tenant_id and r.request_id=p_request;
 if found then
  if old.actor_id<>ctx.actor_id or old.generation<>p_generation or old.operation<>p_operation or old.payload<>p_payload
   then raise exception 'request_conflict' using errcode='23505'; end if;
  return old.result;
 end if;
 select e.employee_id,e.display_name into employee,actor_label
 from nohut_private.app_users u join nohut_private.employee_source_ids m
 on m.restaurant_id=u.restaurant_id and m.local_id=u.pos_employee_id
 join nohut_private.employees e on e.restaurant_id=m.restaurant_id and e.employee_id=m.employee_id
 where u.user_id=ctx.actor_id and u.restaurant_id=ctx.tenant_id and u.active and e.active and e.deleted_at is null for share of m,e;
 if not found then raise exception 'employee_not_linked' using errcode='42501'; end if;
 if exists(select 1 from nohut_private.sync_checkpoints c where c.restaurant_id=ctx.tenant_id and c.last_acked_revision>gate.last_revision)
 then raise exception 'revision_baseline_stale' using errcode='40001'; end if;
 if p_operation<>'open_table' then
  if jsonb_typeof(p_payload->'order_id') is distinct from 'string'
  or jsonb_typeof(p_payload->'expected_version') is distinct from 'number'
  or (p_payload->>'expected_version') !~ '^[1-9][0-9]{0,17}$' then raise exception 'invalid_order' using errcode='22023'; end if;
  oid:=(p_payload->>'order_id')::uuid; expected:=(p_payload->>'expected_version')::bigint;
  select * into o from nohut_private.orders x where x.restaurant_id=ctx.tenant_id and x.order_id=oid for update;
  if not found then raise exception 'unknown_order' using errcode='22023'; end if;
  if o.entity_version<>expected then raise exception 'stale_version' using errcode='40001'; end if;
  if o.source_revision>gate.last_revision then raise exception 'revision_baseline_stale' using errcode='40001'; end if;
  if o.channel<>'masa' or o.status<>'open' or o.closed_at is not null or o.deleted_at is not null or o.cancelled or o.table_released
  then raise exception 'order_not_editable' using errcode='22023'; end if;
  if exists(select 1 from nohut_v7_review.card_evidence e where e.tenant_id=ctx.tenant_id and e.order_id=oid and e.consumed_request is null)
  or exists(select 1 from nohut_private.guest_checks x where x.restaurant_id=ctx.tenant_id and x.order_id=oid and x.deleted_at is null)
  or exists(select 1 from nohut_private.terminal_attempts x where x.restaurant_id=ctx.tenant_id and x.order_id=oid)
  or exists(select 1 from nohut_private.combined_payment_members x where x.restaurant_id=ctx.tenant_id and x.order_id=oid and x.deleted_at is null)
  then raise exception 'unsupported_order_context' using errcode='22023'; end if;
  select coalesce(sum(i.qty::numeric*i.unit_price_kurus),0) into total from nohut_private.order_items i
    where i.restaurant_id=ctx.tenant_id and i.order_id=oid and i.deleted_at is null and not i.voided;
  select coalesce(sum(p.net_kurus),0) into net from nohut_private.payments p
    where p.restaurant_id=ctx.tenant_id and p.order_id=oid and p.deleted_at is null;
  if o.total_kurus is distinct from total or o.paid_kurus<>net or net>total or o.due_kurus<>total-net
  then raise exception 'balance_reconciliation_required' using errcode='22023'; end if;
 end if;
 if p_operation in ('open_table','move_table') then
  if jsonb_typeof(p_payload->'table_id') is distinct from 'string' then raise exception 'invalid_table' using errcode='22023'; end if;
  target_table:=(p_payload->>'table_id')::uuid;
  perform 1 from nohut_private.pos_tables t where t.restaurant_id=ctx.tenant_id and t.table_id=target_table and t.deleted_at is null
   and t.label in ('Masa 1','Masa 2','Masa 3','Masa 4','Masa 5') for share;
  if not found then raise exception 'unknown_table' using errcode='22023'; end if;
  if exists(select 1 from nohut_private.orders x where x.restaurant_id=ctx.tenant_id and x.table_id=target_table
   and x.channel='masa' and x.deleted_at is null and x.closed_at is null and not x.cancelled and not x.table_released)
  then raise exception 'occupied_table' using errcode='23505'; end if;
 end if;
 if p_operation in ('open_table','add_line') then
  if jsonb_typeof(p_payload->'product_id') is distinct from 'string' or jsonb_typeof(p_payload->'product_version_id') is distinct from 'string'
  or jsonb_typeof(p_payload->'qty') is distinct from 'number' or (p_payload->>'qty') !~ '^[1-9][0-9]{0,3}$'
  then raise exception 'invalid_line' using errcode='22023'; end if;
  pid:=(p_payload->>'product_id')::uuid; vid:=(p_payload->>'product_version_id')::uuid; qty:=(p_payload->>'qty')::integer;
  if qty>1000 then raise exception 'invalid_qty' using errcode='22023'; end if;
  select * into product from nohut_private.products p where p.restaurant_id=ctx.tenant_id and p.product_id=pid
    and p.deleted_at is null and p.source_kind in ('localMenu','internalMenu') for share;
  if not found or product.current_version_id is distinct from vid then raise exception 'stale_product' using errcode='40001'; end if;
  select * into pv from nohut_private.product_versions v where v.restaurant_id=ctx.tenant_id and v.product_id=pid
    and v.product_version_id=vid and v.deleted_at is null and v.active and v.available for share;
  if not found then raise exception 'unavailable_product' using errcode='22023'; end if;
  if pv.price_kurus is null or pv.price_kurus<0 or pv.price_kurus>100000000 or coalesce(o.total_kurus,0)::numeric+pv.price_kurus::numeric*qty>1000000000000
  then raise exception 'invalid_total' using errcode='22023'; end if;
 end if;
 revision:=gate.last_revision+1; at_time:=clock_timestamp(); day:=(at_time at time zone 'Europe/Istanbul')::date;
 if p_operation='open_table' then
  -- Experimental allocator derives from all historical numeric IDs. Final
  -- migration must also import the unsynchronized SQLite nextId high-water mark.
  select coalesce(max(case when x.local_order_id ~ '^[0-9]{1,16}$' then x.local_order_id::numeric end),0)+1
   into local_number from nohut_private.orders x where x.restaurant_id=ctx.tenant_id;
  if local_number>9007199254740991 then raise exception 'id_exhausted' using errcode='22023'; end if;
  select coalesce(max(x.daily_number),0)+1 into daily_no from nohut_private.orders x where x.restaurant_id=ctx.tenant_id
    and coalesce(x.number_day,x.business_day)=day;
  oid:=gen_random_uuid();
  insert into nohut_private.orders(restaurant_id,order_id,local_order_id,channel,table_id,opened_at,business_day,number_day,daily_number,
    status,total_kurus,paid_kurus,due_kurus,entity_version,source_revision,updated_at,service_status,service_started_at)
  values(ctx.tenant_id,oid,local_number::text,'masa',target_table,at_time,day,day,daily_no,
    'open',pv.price_kurus*qty,0,pv.price_kurus*qty,1,revision,at_time,'Hazırlanıyor',at_time);
 elsif p_operation='add_line' then
  update nohut_private.orders x set total_kurus=x.total_kurus+pv.price_kurus*qty,due_kurus=x.due_kurus+pv.price_kurus*qty,
   entity_version=x.entity_version+1,source_revision=revision,updated_at=at_time,service_status='Hazırlanıyor',
   service_started_at=at_time,ready_at=null,delivered_at=null where x.restaurant_id=ctx.tenant_id and x.order_id=oid;
 elsif p_operation='move_table' then
  update nohut_private.orders x set table_id=target_table,entity_version=x.entity_version+1,source_revision=revision,updated_at=at_time
   where x.restaurant_id=ctx.tenant_id and x.order_id=oid;
 else
  if o.due_kurus<>0 then raise exception 'outstanding_balance' using errcode='22023'; end if;
  update nohut_private.orders x set status='closed',closed_at=at_time,table_released=true,
   entity_version=x.entity_version+1,source_revision=revision,updated_at=at_time where x.restaurant_id=ctx.tenant_id and x.order_id=oid;
 end if;
 if p_operation in ('open_table','add_line') then
  select coalesce(max(b.local_batch_id),0)+1 into batch_number from nohut_private.order_batches b where b.restaurant_id=ctx.tenant_id and b.order_id=oid;
  batch:=gen_random_uuid(); item:=gen_random_uuid();
  insert into nohut_private.order_batches(restaurant_id,order_id,batch_id,employee_id,staff_label_at_sale,created_at,entity_version,source_revision,updated_at,local_batch_id)
  values(ctx.tenant_id,oid,batch,employee,actor_label,at_time,1,revision,at_time,batch_number);
  insert into nohut_private.order_items(restaurant_id,order_id,batch_id,item_id,product_id,product_version_id,sale_label,original_qty,qty,unit_price_kurus,
   entity_version,source_revision,updated_at,local_line_key,source_product_local_id)
  values(ctx.tenant_id,oid,batch,item,pid,vid,pv.label_tr,qty,qty,pv.price_kurus,1,revision,at_time,batch_number::text||':0',product.local_id);
 end if;
 insert into nohut_private.order_events(restaurant_id,order_id,event_id,message,entity_version,source_revision,updated_at)
 values(ctx.tenant_id,oid,gen_random_uuid(),case p_operation when 'open_table' then 'Sipariş oluşturuldu · Cloud'
 when 'add_line' then 'Ek sipariş · Cloud' when 'move_table' then 'Masa aktarıldı · Cloud' else 'Masa kapatıldı · Cloud' end,1,revision,at_time);
 select * into strict o from nohut_private.orders x where x.restaurant_id=ctx.tenant_id and x.order_id=oid;
 answer:=jsonb_build_object('status','confirmed','request_id',p_request,'order_id',oid,'version',o.entity_version,
 'table_id',o.table_id,'total_kurus',o.total_kurus,'paid_kurus',o.paid_kurus,'due_kurus',o.due_kurus,
 'daily_number',o.daily_number,'closed',o.status='closed','source_revision',revision);
 insert into nohut_v7_review.canonical_receipt(tenant_id,request_id,actor_id,generation,operation,payload,result)
 values(ctx.tenant_id,p_request,ctx.actor_id,p_generation,p_operation,p_payload,answer);
 update nohut_v7_review.canonical_write_gate g set last_revision=revision where g.tenant_id=ctx.tenant_id;
 return answer;
end $$;
revoke all on function nohut_v7_review.canonical_order_session(uuid,bigint,bigint,uuid,text,jsonb) from public,anon,authenticated,service_role;
