-- Disposable synthetic data only. Roll back all fixture and payment writes.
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
 o uuid:='76000000-0000-4000-8000-000000000001';
 e uuid:='79000000-0000-4000-8000-000000000001';
 r uuid:='7a000000-0000-4000-8000-000000000001';
 answer jsonb; final_answer jsonb;
begin
 perform set_config('request.jwt.claims','{"sub":"72000000-0000-4000-8000-000000000001","session_id":"74000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}',true);
 if has_function_privilege('authenticated','nohut_v7_review.canonical_cash_session(uuid,bigint,bigint,uuid,uuid,bigint,bigint,bigint)','execute') then
  raise exception 'public cash RPC exposed'; end if;
 begin perform nohut_v7_review.canonical_cash_session(d,1,1,r,o,1,4000,5000);
  raise exception 'disabled gate bypass'; exception when insufficient_privilege then
  if sqlerrm<>'canonical_writes_disabled' then raise; end if; end;
 update nohut_v7_review.canonical_write_gate set enabled=true where tenant_id=t;
 begin perform nohut_v7_review.canonical_cash_session(d,1,1,r,o,1,4000,5000);
  raise exception 'legacy authority bypass'; exception when insufficient_privilege then
  if sqlerrm<>'legacy_authority_active' then raise; end if; end;
 -- This retirement is only inside the rolled-back synthetic fixture.
 update nohut_private.authority_epochs set retired_at=now() where restaurant_id=t;
 begin perform nohut_v7_review.canonical_cash_session(d,1,1,r,o,1,4000,5000);
  raise exception 'unlinked actor accepted'; exception when insufficient_privilege then
  if sqlerrm<>'employee_not_linked' then raise; end if; end;
 insert into nohut_private.employees(restaurant_id,employee_id,display_name,active,entity_version,source_revision,updated_at,payroll_eligible)
 values(t,e,'Synthetic employee',true,1,1,now(),false);
 insert into nohut_private.employee_source_ids(restaurant_id,local_id,employee_id,local_role)
 values(t,1,e,'Yönetici');
 update nohut_private.app_users set pos_employee_id=1 where user_id=u;
 begin perform nohut_v7_review.canonical_cash_session(d,1,1,r,o,1,10001,11000);
  raise exception 'overpayment accepted'; exception when invalid_parameter_value then
  if sqlerrm<>'overpayment' then raise; end if; end;
 begin perform nohut_v7_review.canonical_cash_session(d,1,1,r,o,1,4000,3000);
  raise exception 'short cash accepted'; exception when invalid_parameter_value then null; end;
 answer:=nohut_v7_review.canonical_cash_session(d,1,1,r,o,1,4000,5000);
 if answer->>'status'<>'confirmed' or answer->>'paid_kurus'<>'9000'
 or answer->>'due_kurus'<>'6000' or answer->>'change_kurus'<>'1000'
 or answer->>'version'<>'2' then raise exception 'partial payment mismatch'; end if;
 if nohut_v7_review.canonical_cash_session(d,1,1,r,o,1,4000,5000)<>answer then
  raise exception 'lost ACK returned different receipt'; end if;
 begin perform nohut_v7_review.canonical_cash_session(d,1,1,r,o,1,4001,5000);
  raise exception 'request payload changed'; exception when unique_violation then null; end;
 begin perform nohut_v7_review.canonical_cash_session(d,1,1,gen_random_uuid(),o,1,4000,5000);
  raise exception 'stale write accepted'; exception when serialization_failure then null; end;
 final_answer:=nohut_v7_review.canonical_cash_session(d,1,1,gen_random_uuid(),o,2,6000,6000);
 if final_answer->>'due_kurus'<>'0' or final_answer->>'paid_kurus'<>'15000'
 or final_answer->>'version'<>'3' then raise exception 'full payment mismatch'; end if;
 if (select count(*) from nohut_private.payments where restaurant_id=t and order_id=o)<>3
 or (select sum(net_kurus) from nohut_private.payments where restaurant_id=t and order_id=o)<>15000
 or (select count(*) from nohut_v7_review.canonical_receipt where tenant_id=t)<>2
 or (select count(*) from nohut_private.order_events where restaurant_id=t and order_id=o)<>2
 or not exists(select 1 from nohut_private.payments where restaurant_id=t and payment_id=(answer->>'payment_id')::uuid and employee_id=e and change_kurus=1000)
 then raise exception 'atomic ledger/receipt/audit mismatch'; end if;
 if nohut_v7_review.canonical_inventory(t)#>>'{checks,local_payment_net_mismatch}'<>'0' then
  raise exception 'reconciliation mismatch'; end if;
end $$;
rollback;
