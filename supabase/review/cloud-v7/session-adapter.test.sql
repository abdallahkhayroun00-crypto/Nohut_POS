-- Disposable CI only. auth.uid() is supplied by existing CI stub.
-- Provider sessions stand-in has only the fields checked by the adapter.
begin;
create table auth.sessions(id uuid primary key,user_id uuid not null,not_after timestamptz);
insert into nohut_private.restaurants(restaurant_id) values
 ('60000000-0000-4000-8000-000000000001'),
 ('60000000-0000-4000-8000-000000000002');
insert into nohut_v7_review.tenant values
 ('60000000-0000-4000-8000-000000000001'),
 ('60000000-0000-4000-8000-000000000002');
insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner) values
 ('61000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000001','synthetic-owner','Yönetici',true),
 ('61000000-0000-4000-8000-000000000002','60000000-0000-4000-8000-000000000001','synthetic-staff','Personel',false),
 ('61000000-0000-4000-8000-000000000003','60000000-0000-4000-8000-000000000002','synthetic-other','Yönetici',true);
insert into nohut_private.user_grants(user_id,operation_id)
 select '61000000-0000-4000-8000-000000000002'::uuid,g from unnest(array['orders.create','tables.view']) g;
insert into nohut_private.devices(device_id,user_id,client,pin_verifier) values
 ('62000000-0000-4000-8000-000000000001','61000000-0000-4000-8000-000000000001','windows','synthetic-only'),
 ('62000000-0000-4000-8000-000000000002','61000000-0000-4000-8000-000000000002','personel','synthetic-only'),
 ('62000000-0000-4000-8000-000000000003','61000000-0000-4000-8000-000000000003','yonetici','synthetic-only');
insert into nohut_private.sessions(session_id,user_id,device_id) values
 ('63000000-0000-4000-8000-000000000001','61000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000001'),
 ('63000000-0000-4000-8000-000000000002','61000000-0000-4000-8000-000000000002','62000000-0000-4000-8000-000000000002'),
 ('63000000-0000-4000-8000-000000000003','61000000-0000-4000-8000-000000000003','62000000-0000-4000-8000-000000000003');
insert into auth.sessions(id,user_id) select session_id,user_id from nohut_private.sessions where user_id in
 ('61000000-0000-4000-8000-000000000001','61000000-0000-4000-8000-000000000002','61000000-0000-4000-8000-000000000003');
insert into nohut_v7_review.cutover_gate(tenant_id,generation) select id,1 from nohut_v7_review.tenant where id::text like '60000000-%';
insert into nohut_v7_review.product values
 ('60000000-0000-4000-8000-000000000001','64000000-0000-4000-8000-000000000001',15000,true);
do $$
declare
 t uuid:='60000000-0000-4000-8000-000000000001';
 u uuid:='61000000-0000-4000-8000-000000000001';
 staff uuid:='61000000-0000-4000-8000-000000000002';
 d uuid:='62000000-0000-4000-8000-000000000001';
 sd uuid:='62000000-0000-4000-8000-000000000002';
 s uuid:='63000000-0000-4000-8000-000000000001';
 ss uuid:='63000000-0000-4000-8000-000000000002';
 o uuid:='65000000-0000-4000-8000-000000000001';
 p jsonb:=jsonb_build_object('order_id',o,'table_no',1,'product_id','64000000-0000-4000-8000-000000000001','qty',1);
 v bigint; sv bigint; ans jsonb;
begin
 select permission_version into v from nohut_private.app_users where user_id=u;
 select permission_version into sv from nohut_private.app_users where user_id=staff;
 if has_function_privilege('authenticated','nohut_v7_review.execute_session(uuid,bigint,bigint,uuid,text,jsonb)','execute') or
    has_function_privilege('anon','nohut_v7_review.read_tables_session(uuid,bigint,bigint)','execute') then raise exception 'public access'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'role','authenticated','aal','aal2')::text,true);
 begin perform nohut_v7_review.execute_session(d,v,1,gen_random_uuid(),'open_table',p); raise exception 'gate bypass'; exception when insufficient_privilege then null; end;
 update nohut_v7_review.cutover_gate set enabled=true where tenant_id=t;
 begin perform nohut_v7_review.execute_session(d,v,1,gen_random_uuid(),'open_table',p); raise exception 'unlock bypass'; exception when insufficient_privilege then null; end;
 insert into nohut_v7_review.trusted_unlock(session_id,user_id,device_id,permission_version,expires_at)
 values(s,u,d,v,now()+interval '10 minutes'),(ss,staff,sd,sv,now()+interval '10 minutes');
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'role','authenticated','aal','aal1')::text,true);
 begin perform nohut_v7_review.execute_session(d,v,1,gen_random_uuid(),'open_table',p); raise exception 'MFA bypass'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',staff,'session_id',ss,'role','authenticated','aal','aal1')::text,true);
 begin perform nohut_v7_review.execute_session(d,sv,1,gen_random_uuid(),'open_table',p); raise exception 'foreign device'; exception when insufficient_privilege then null; end;
 ans:=nohut_v7_review.execute_session(sd,sv,1,gen_random_uuid(),'open_table',p);
 if ans->>'total_kurus'<>'15000' then raise exception 'staff create failed'; end if;
 begin perform nohut_v7_review.execute_session(sd,sv,1,gen_random_uuid(),'cash_payment',jsonb_build_object('order_id',o,'expected_version',1,'amount',15000,'received',15000)); raise exception 'grant bypass'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'role','authenticated','aal','aal2')::text,true);
 ans:=nohut_v7_review.read_tables_session(d,v,1);
 if jsonb_array_length(ans->'orders')<>1 then raise exception 'cross-client read mismatch'; end if;
 begin perform nohut_v7_review.read_tables_session(d,v,2); raise exception 'generation bypass'; exception when insufficient_privilege then null; end;
 begin perform nohut_v7_review.read_tables_session(d,v+1,1); raise exception 'permission version bypass'; exception when insufficient_privilege then null; end;
 delete from auth.sessions where id=s;
 begin perform nohut_v7_review.read_tables_session(d,v,1); raise exception 'revoked provider session accepted'; exception when insufficient_privilege then null; end;
 if (select count(*) from nohut_v7_review.receipt where tenant_id=t)<>1 then raise exception 'unexpected business effects'; end if;
end $$;
rollback;
