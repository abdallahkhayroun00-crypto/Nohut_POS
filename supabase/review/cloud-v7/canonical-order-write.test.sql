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
 body:=jsonb_build_object('table_id',t2,'product_id',p,'product_version_id',v,'qty',2);
 if has_function_privilege('authenticated','nohut_v7_review.canonical_order_session(uuid,bigint,bigint,uuid,text,jsonb)','execute') then raise exception 'public API exposed'; end if;
 begin perform nohut_v7_review.canonical_order_session(d,1,1,r,'open_table',body);
  raise exception 'disabled gate bypass'; exception when insufficient_privilege then if sqlerrm<>'canonical_writes_disabled' then raise; end if; end;
 update nohut_v7_review.canonical_write_gate set enabled=true where tenant_id=t;
 begin perform nohut_v7_review.canonical_order_session(d,1,1,r,'open_table',body);
  raise exception 'active legacy bypass'; exception when insufficient_privilege then if sqlerrm<>'legacy_authority_active' then raise; end if; end;
 update nohut_private.authority_epochs set retired_at=now() where restaurant_id=t;
 begin perform nohut_v7_review.canonical_order_session(d,1,1,r,'open_table',body||jsonb_build_object('table_id',t1));
  raise exception 'occupied table accepted'; exception when unique_violation then null; end;
 begin perform nohut_v7_review.canonical_order_session(d,1,1,r,'open_table',body||jsonb_build_object('product_version_id',gen_random_uuid()));
  raise exception 'stale product accepted'; exception when serialization_failure then null; end;
 begin perform nohut_v7_review.canonical_order_session(d,1,1,r,'open_table',body||'{"price":1}');
  raise exception 'client price accepted'; exception when invalid_parameter_value then null; end;
 first:=nohut_v7_review.canonical_order_session(d,1,1,r,'open_table',body);
 o:=(first->>'order_id')::uuid;
 if first->>'total_kurus'<>'30000' or first->>'version'<>'1' then raise exception 'open order mismatch'; end if;
 if nohut_v7_review.canonical_order_session(d,1,1,r,'open_table',body)<>first then raise exception 'replay mismatch'; end if;
 begin perform nohut_v7_review.canonical_order_session(d,1,1,r,'open_table',body||'{"qty":1}');
  raise exception 'changed request accepted'; exception when unique_violation then null; end;
 begin perform nohut_v7_review.canonical_order_session(d,1,1,gen_random_uuid(),'close_table',jsonb_build_object('order_id',o,'expected_version',1));
  raise exception 'unpaid close accepted'; exception when invalid_parameter_value then if sqlerrm<>'outstanding_balance' then raise; end if; end;
 x:=nohut_v7_review.canonical_order_session(d,1,1,gen_random_uuid(),'add_line',jsonb_build_object('order_id',o,'expected_version',1,'product_id',p,'product_version_id',v,'qty',1));
 if x->>'total_kurus'<>'45000' or x->>'due_kurus'<>'45000' or x->>'version'<>'2' then raise exception 'add line mismatch'; end if;
 begin perform nohut_v7_review.canonical_order_session(d,1,1,gen_random_uuid(),'move_table',jsonb_build_object('order_id',o,'expected_version',1,'table_id',t3));
  raise exception 'stale order accepted'; exception when serialization_failure then null; end;
 x:=nohut_v7_review.canonical_order_session(d,1,1,gen_random_uuid(),'move_table',jsonb_build_object('order_id',o,'expected_version',2,'table_id',t3));
 if x->>'table_id'<>t3::text or x->>'version'<>'3' then raise exception 'move mismatch'; end if;
 begin perform nohut_v7_review.canonical_cash_session(d,1,1,r,o,3,45000,45000);
  raise exception 'cross-operation receipt reuse accepted'; exception when unique_violation then null; end;
 x:=nohut_v7_review.canonical_cash_session(d,1,1,gen_random_uuid(),o,3,45000,50000);
 if x->>'due_kurus'<>'0' or x->>'change_kurus'<>'5000' then raise exception 'cash mismatch'; end if;
 x:=nohut_v7_review.canonical_order_session(d,1,1,gen_random_uuid(),'close_table',jsonb_build_object('order_id',o,'expected_version',4));
 if x->>'closed'<>'true' or x->>'version'<>'5' then raise exception 'close mismatch'; end if;
 if (select count(*) from nohut_private.order_batches where restaurant_id=t and order_id=o)<>2
 or (select sum(qty::bigint*unit_price_kurus) from nohut_private.order_items where restaurant_id=t and order_id=o)<>45000
 or (select count(*) from nohut_v7_review.canonical_receipt where tenant_id=t)<>5
 or (select count(*) from nohut_private.order_events where restaurant_id=t and order_id=o)<>5
 or not exists(select 1 from nohut_private.orders where restaurant_id=t and order_id=o and table_released and closed_at is not null)
 then raise exception 'canonical lifecycle reconciliation mismatch'; end if;
end $$;
rollback;
