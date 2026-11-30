-- Synthetic lifecycle on the existing migrated schema. All writes rolled back.
begin;
create table auth.sessions(id uuid primary key,user_id uuid not null,not_after timestamptz);
insert into nohut_private.restaurants(restaurant_id) values
 ('71000000-0000-4000-8000-000000000001'),('71000000-0000-4000-8000-000000000002');
insert into nohut_v7_review.tenant values ('71000000-0000-4000-8000-000000000001');
insert into nohut_v7_review.cutover_gate values ('71000000-0000-4000-8000-000000000001',true,1);
insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner) values
 ('72000000-0000-4000-8000-000000000001','71000000-0000-4000-8000-000000000001','canonical-owner','Yönetici',true);
insert into nohut_private.devices(device_id,user_id,client,pin_verifier) values
 ('73000000-0000-4000-8000-000000000001','72000000-0000-4000-8000-000000000001','yonetici','synthetic-only');
insert into nohut_private.sessions(session_id,user_id,device_id) values
 ('74000000-0000-4000-8000-000000000001','72000000-0000-4000-8000-000000000001','73000000-0000-4000-8000-000000000001');
insert into auth.sessions values ('74000000-0000-4000-8000-000000000001','72000000-0000-4000-8000-000000000001',null);
insert into nohut_v7_review.trusted_unlock(session_id,user_id,device_id,permission_version,expires_at)
 values ('74000000-0000-4000-8000-000000000001','72000000-0000-4000-8000-000000000001','73000000-0000-4000-8000-000000000001',1,now()+interval '10 minutes');
insert into nohut_private.pos_tables(restaurant_id,table_id,label,entity_version,source_revision,updated_at) values
 ('71000000-0000-4000-8000-000000000001','75000000-0000-4000-8000-000000000001','Masa 1',1,1,now()),
 ('71000000-0000-4000-8000-000000000002','75000000-0000-4000-8000-000000000002','Other restaurant',1,1,now());
insert into nohut_private.orders(restaurant_id,order_id,local_order_id,channel,table_id,opened_at,business_day,daily_number,status,total_kurus,paid_kurus,due_kurus,entity_version,source_revision,updated_at) values
 ('71000000-0000-4000-8000-000000000001','76000000-0000-4000-8000-000000000001','123','masa','75000000-0000-4000-8000-000000000001',now(),current_date,1,'open',15000,5000,10000,1,1,now());
insert into nohut_private.payments(restaurant_id,order_id,payment_id,method,amount_kurus,net_kurus,received_kurus,change_kurus,recorded_at,entity_version,source_revision,updated_at)
 values ('71000000-0000-4000-8000-000000000001','76000000-0000-4000-8000-000000000001','77000000-0000-4000-8000-000000000001','nakit',5000,5000,6000,1000,now(),1,1,now());

insert into nohut_v7_review.canonical_write_gate(tenant_id,generation,last_revision)
 values ('71000000-0000-4000-8000-000000000001',1,1);
insert into nohut_private.authority_epochs(restaurant_id,authority_epoch,created_at)
 values ('71000000-0000-4000-8000-000000000001','78000000-0000-4000-8000-000000000001',now());

do $$
declare
 t uuid:='71000000-0000-4000-8000-000000000001';
 d uuid:='73000000-0000-4000-8000-000000000001';
 u uuid:='72000000-0000-4000-8000-000000000001';
 e uuid:='79000000-0000-4000-8000-000000000001';
 t1 uuid:='75000000-0000-4000-8000-000000000001';
 t2 uuid:='75000000-0000-4000-8000-000000000003';
 t3 uuid:='75000000-0000-4000-8000-000000000004';
 p uuid:='7b000000-0000-4000-8000-000000000001';
 v uuid:='7c000000-0000-4000-8000-000000000001';
 r uuid:='7d000000-0000-4000-8000-000000000001';
 o uuid; x jsonb; first jsonb; body jsonb;
 existing_order uuid:='76000000-0000-4000-8000-000000000001';
 proof uuid:='7e000000-0000-4000-8000-000000000001';
 g1 uuid:='7f000000-0000-4000-8000-000000000001';
 item uuid;
begin
 perform set_config('request.jwt.claims','{"sub":"72000000-0000-4000-8000-000000000001","session_id":"74000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}',true);
 insert into nohut_private.employees(restaurant_id,employee_id,display_name,active,entity_version,source_revision,updated_at,payroll_eligible)
 values(t,e,'Synthetic employee',true,1,1,now(),false);
 insert into nohut_private.employee_source_ids(restaurant_id,local_id,employee_id,local_role) values(t,1,e,'Yönetici');
 update nohut_private.app_users set pos_employee_id=1 where user_id=u;
 insert into nohut_private.pos_tables(restaurant_id,table_id,label,entity_version,source_revision,updated_at)
 values(t,t2,'Masa 2',1,1,now()),(t,t3,'Masa 3',1,1,now());
 insert into nohut_private.products(restaurant_id,product_id,local_id,source_kind,entity_version,source_revision,updated_at)
 values(t,p,17,'localMenu',1,1,now());
 insert into nohut_private.product_versions(restaurant_id,product_id,product_version_id,label_tr,price_kurus,content_sha256,entity_version,source_revision,updated_at,active,available)
 values(t,p,v,'Synthetic falafel',15000,repeat('a',64),1,1,now(),true,true);
 update nohut_private.products set current_version_id=v where restaurant_id=t and product_id=p;

 update nohut_v7_review.canonical_write_gate set enabled=true where tenant_id=t;
 update nohut_private.authority_epochs set retired_at=now() where restaurant_id=t;
 if has_function_privilege('authenticated','nohut_v7_review.canonical_split_session(uuid,bigint,bigint,uuid,uuid,bigint,bigint,bigint,bigint,uuid)','execute') then raise exception 'payment API exposed'; end if;
 -- A real existing unresolved terminal operation must still block manual recording.
 insert into nohut_v7_review.card_evidence(tenant_id,evidence_id,order_id,generation,expected_version,amount_kurus,transaction_id,approved_at)
 values(t,proof,existing_order,1,1,6000,'synthetic-pending-only',now());
 begin perform nohut_v7_review.canonical_split_session(d,1,1,r,existing_order,1,4000,6000,5000,null);
  raise exception 'pending evidence bypass accepted'; exception when invalid_parameter_value then if sqlerrm<>'other_card_evidence_pending' then raise; end if; end;
 begin perform nohut_v7_review.canonical_cash_session(d,1,1,gen_random_uuid(),existing_order,1,1000,1000);
  raise exception 'cash bypass accepted'; exception when invalid_parameter_value then if sqlerrm<>'unsupported_payment_context' then raise; end if; end;
 -- Remove only synthetic fixture; no production evidence is deleted.
 delete from nohut_v7_review.card_evidence where tenant_id=t and evidence_id=proof;
 first:=nohut_v7_review.canonical_split_session(d,1,1,r,existing_order,1,4000,6000,5000,null);
 if first->>'due_kurus'<>'0' or first->>'change_kurus'<>'1000' or first->>'paid_kurus'<>'15000'
 or first->>'card_mode'<>'manual' or first->>'bank_authorization'<>'false' then raise exception 'manual mixed payment mismatch'; end if;
 if nohut_v7_review.canonical_split_session(d,1,1,r,existing_order,1,4000,6000,5000,null)<>first then raise exception 'replay mismatch'; end if;
 if not exists(select 1 from nohut_private.payments p where p.restaurant_id=t and p.payment_id=(first->>'card_payment_id')::uuid and p.method='kart' and p.amount_kurus=6000 and p.transaction_id is null and p.terminal_reference is null)
 or (select count(*) from nohut_private.payments where restaurant_id=t and order_id=existing_order)<>3
 or not exists(select 1 from nohut_private.order_events where restaurant_id=t and order_id=existing_order and message='Kart (manuel kayıt) · Cloud') then raise exception 'manual mixed ledger mismatch'; end if;
 begin perform nohut_v7_review.canonical_split_session(d,1,1,gen_random_uuid(),existing_order,1,0,6000,0,null);
  raise exception 'stale duplicate accepted'; exception when serialization_failure then null; end;
 body:=jsonb_build_object('table_id',t2,'product_id',p,'product_version_id',v,'qty',2);
 x:=nohut_v7_review.canonical_order_session(d,1,1,gen_random_uuid(),'open_table',body);
 o:=(x->>'order_id')::uuid;
 select item_id into strict item from nohut_private.order_items where restaurant_id=t and order_id=o;
 insert into nohut_private.guest_checks(restaurant_id,order_id,guest_id,local_id,label,allocated_kurus,paid_kurus,balance_kurus,entity_version,source_revision,updated_at)
 values(t,o,g1,1,'Synthetic guest A',10000,0,10000,1,3,now()),
 (t,o,'7f000000-0000-4000-8000-000000000002',2,'Synthetic guest B',20000,0,20000,1,3,now());
 insert into nohut_private.guest_allocations(restaurant_id,order_id,guest_id,allocation_id,item_id,local_line_key,amount_kurus,entity_version,source_revision,updated_at)
 values(t,o,g1,gen_random_uuid(),item,'1:0',10000,1,3,now()),
 (t,o,'7f000000-0000-4000-8000-000000000002',gen_random_uuid(),item,'1:0',20000,1,3,now());
 begin perform nohut_v7_review.canonical_split_session(d,1,1,gen_random_uuid(),o,1,10001,0,10001,g1);
  raise exception 'guest overpay accepted'; exception when invalid_parameter_value then if sqlerrm<>'guest_overpayment_or_unknown' then raise; end if; end;
 begin perform nohut_v7_review.canonical_split_session(d,1,1,gen_random_uuid(),o,1,1000,0,1000,null);
  raise exception 'missing guest accepted'; exception when invalid_parameter_value then if sqlerrm<>'guest_required' then raise; end if; end;
 x:=nohut_v7_review.canonical_split_session(d,1,1,gen_random_uuid(),o,1,10000,0,11000,g1);
 if x->>'due_kurus'<>'20000' or not exists(select 1 from nohut_private.guest_checks g where g.restaurant_id=t and g.order_id=o and g.guest_id=g1 and g.paid_kurus=10000 and g.balance_kurus=0) then raise exception 'guest cash mismatch'; end if;
 x:=nohut_v7_review.canonical_split_session(d,1,1,gen_random_uuid(),o,2,0,20000,0,'7f000000-0000-4000-8000-000000000002');
 if x->>'card_mode'<>'manual' or x->>'bank_authorization'<>'false' then raise exception 'manual guest card misclassified'; end if;
 if x->>'due_kurus'<>'0' or (select sum(g.balance_kurus) from nohut_private.guest_checks g where g.restaurant_id=t and g.order_id=o)<>0
 or (select sum(net_kurus) from nohut_private.payments where restaurant_id=t and order_id=o)<>30000 then raise exception 'guest card mismatch'; end if;
end $$;
rollback;
