-- Synthetic fixtures only; no provider request, no real credential.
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

insert into nohut_v7_review.trendyol_gate(tenant_id,generation,supplier_id,store_id)
 values('71000000-0000-4000-8000-000000000001',1,'123','456');
insert into nohut_private.authority_epochs(restaurant_id,authority_epoch,created_at)
 values('71000000-0000-4000-8000-000000000001','78000000-0000-4000-8000-000000000001',now());
insert into nohut_private.platform_order_records(restaurant_id,order_id,platform,external_supplier_id,external_store_id,external_order_id,status,entity_version,source_revision,updated_at)
 values('71000000-0000-4000-8000-000000000001','76000000-0000-4000-8000-000000000001','trendyol','123','456','synthetic-package','Created',1,1,now());
do $$
declare t uuid:='71000000-0000-4000-8000-000000000001';
 d uuid:='73000000-0000-4000-8000-000000000001';
 r uuid:='7a000000-0000-4000-8000-000000000001';
 r2 uuid:='7a000000-0000-4000-8000-000000000002';
 permit uuid; x jsonb;
begin
 perform set_config('request.jwt.claims','{"sub":"72000000-0000-4000-8000-000000000001","session_id":"74000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}',true);
 if has_function_privilege('authenticated','nohut_v7_review.trendyol_reserve(uuid,bigint,uuid,text)','execute') or has_function_privilege('service_role','nohut_v7_review.trendyol_observe(uuid,bigint,uuid,uuid,text)','execute') then raise exception 'worker exposed'; end if;
 begin perform nohut_v7_review.trendyol_enqueue(d,1,1,r,'synthetic-package','accept',15); raise exception 'disabled gate bypass'; exception when insufficient_privilege then if sqlerrm<>'provider_disabled' then raise; end if; end;
 update nohut_v7_review.trendyol_gate set enabled=true where tenant_id=t;
 begin perform nohut_v7_review.trendyol_enqueue(d,1,1,r,'synthetic-package','accept',15); raise exception 'legacy bypass'; exception when insufficient_privilege then if sqlerrm<>'legacy_authority_active' then raise; end if; end;
 update nohut_private.authority_epochs set retired_at=now() where restaurant_id=t;
 begin perform nohut_v7_review.trendyol_enqueue(d,1,1,r,'unknown-package','accept',15); raise exception 'unknown package accepted'; exception when invalid_parameter_value then null; end;
 x:=nohut_v7_review.trendyol_enqueue(d,1,1,r,'synthetic-package','accept',15);
 if x->>'state'<>'queued' then raise exception 'queue failed'; end if;
 if nohut_v7_review.trendyol_enqueue(d,1,1,r,'synthetic-package','accept',15)<>x then raise exception 'replay mismatch'; end if;
 begin perform nohut_v7_review.trendyol_enqueue(d,1,1,gen_random_uuid(),'synthetic-package','accept',15); raise exception 'second request accepted'; exception when unique_violation then null; end;
 x:=nohut_v7_review.trendyol_reserve(t,1,r,'Created');
 if x->>'dispatch'<>'true' then raise exception 'first permit missing'; end if;
 permit:=(x->>'dispatch_id')::uuid;
 x:=nohut_v7_review.trendyol_reserve(t,1,r,'Created');
 if x->>'dispatch'<>'false' or x ? 'dispatch_id' then raise exception 'duplicate dispatch'; end if;
 x:=nohut_v7_review.trendyol_observe(t,1,r,permit,null);
 if x->>'state'<>'unknown' then raise exception 'unknown outcome not retained'; end if;
 if nohut_v7_review.trendyol_reserve(t,1,r,'Created')->>'dispatch'<>'false' then raise exception 'ambiguous PUT retry'; end if;
 begin perform nohut_v7_review.trendyol_observe(t,1,r,gen_random_uuid(),'Picking'); raise exception 'wrong permit accepted'; exception when insufficient_privilege then null; end;
 if nohut_v7_review.trendyol_observe(t,1,r,permit,'Picking')->>'state'<>'confirmed' then raise exception 'readback not confirmed'; end if;
 x:=nohut_v7_review.trendyol_enqueue(d,1,1,r2,'synthetic-package','ready',null);
 if nohut_v7_review.trendyol_reserve(t,1,r2,'Invoiced')->>'state'<>'no_change' then raise exception 'already ready not detected'; end if;
 if (select count(*) from nohut_v7_review.trendyol_job where tenant_id=t and dispatch_id is not null)<>1 then raise exception 'unexpected dispatch count'; end if;
end $$;
rollback;
