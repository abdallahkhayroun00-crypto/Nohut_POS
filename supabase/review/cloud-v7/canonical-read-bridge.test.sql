-- Run after session-adapter.test.sql (which rolls back its fixtures).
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
do $$
declare t uuid:='71000000-0000-4000-8000-000000000001';
 d uuid:='73000000-0000-4000-8000-000000000001'; before jsonb; after jsonb; ans jsonb;
begin
 perform set_config('request.jwt.claims','{"sub":"72000000-0000-4000-8000-000000000001","session_id":"74000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}',true);
 ans:=nohut_v7_review.canonical_tables_session(d,1,1);
 if jsonb_array_length(ans->'tables')<>1 or ans#>>'{tables,0,orders,0,order_id}'<>'76000000-0000-4000-8000-000000000001'
  or ans#>>'{tables,0,orders,0,due_kurus}'<>'10000' then raise exception 'canonical table read mismatch'; end if;
 if nohut_v7_review.canonical_menu_session(d,1,1)->'products'<>'[]'::jsonb then raise exception 'unexpected catalog'; end if;
 before:=nohut_v7_review.canonical_inventory(t);
 if before#>>'{tables,orders,rows}'<>'1' or before#>>'{tables,payments,rows}'<>'1'
   or before#>>'{local_order_totals,paid_kurus}'<>'5000'
   or before#>>'{checks,local_payment_net_mismatch}'<>'0'
   or before#>>'{checks,invalid_local_balance}'<>'0'
   or before->>'cutover_ready'<>'false' then raise exception 'inventory mismatch'; end if;
 if before<>nohut_v7_review.canonical_inventory(t) then raise exception 'inventory unstable'; end if;
 update nohut_private.payments set net_kurus=4000 where restaurant_id=t;
 after:=nohut_v7_review.canonical_inventory(t);
 if after#>>'{checks,local_payment_net_mismatch}'<>'1'
   or after#>>'{tables,payments,sha256}'=before#>>'{tables,payments,sha256}'
   or after#>>'{tables,orders,sha256}'<>before#>>'{tables,orders,sha256}' then raise exception 'changed payment not detected'; end if;
 if has_function_privilege('authenticated','nohut_v7_review.canonical_inventory(uuid)','execute') then raise exception 'inventory exposed'; end if;
end $$;
rollback;
