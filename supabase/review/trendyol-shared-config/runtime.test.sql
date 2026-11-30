-- Disposable runtime privilege test, no real credentials.
begin;
create table if not exists auth.sessions(id uuid primary key,user_id uuid not null,not_after timestamptz);
insert into nohut_private.restaurants(restaurant_id) values('71000000-0000-4000-8000-000000000001');
insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner)
 values('72000000-0000-4000-8000-000000000001','71000000-0000-4000-8000-000000000001','synthetic-owner','Yönetici',true);
insert into nohut_private.devices(device_id,user_id,client,pin_verifier)
 values('73000000-0000-4000-8000-000000000001','72000000-0000-4000-8000-000000000001','windows','synthetic-only');
insert into auth.sessions(id,user_id,not_after)
 values('74000000-0000-4000-8000-000000000001','72000000-0000-4000-8000-000000000001',null);
insert into nohut_private.integration_owner_sessions(session_id,user_id,device_id,expires_at)
 values('74000000-0000-4000-8000-000000000001','72000000-0000-4000-8000-000000000001','73000000-0000-4000-8000-000000000001',now()+interval '10 minutes');
insert into nohut_private.authority_epochs(restaurant_id,authority_epoch,created_at)
 values('71000000-0000-4000-8000-000000000001','78000000-0000-4000-8000-000000000001',now());
insert into nohut_private.windows_agents(agent_id,restaurant_id,authority_epoch,windows_device_id,token_sha256,created_at,expires_at)
 values('79000000-0000-4000-8000-000000000001','71000000-0000-4000-8000-000000000001','78000000-0000-4000-8000-000000000001','73000000-0000-4000-8000-000000000001',sha256(convert_to(repeat('a',64),'UTF8')),now(),now()+interval '10 minutes');
set local role nohut_integration_runtime;
do $$
declare t uuid:='71000000-0000-4000-8000-000000000001';u uuid:='72000000-0000-4000-8000-000000000001';d uuid:='73000000-0000-4000-8000-000000000001';s uuid:='74000000-0000-4000-8000-000000000001';k text:=repeat('a',64);r jsonb;
begin
 if has_table_privilege(current_user,'nohut_private.windows_agents','select') or has_table_privilege(current_user,'nohut_private.google_shared_config','select') or has_table_privilege(current_user,'nohut_private.trendyol_shared_config','insert') then raise exception 'direct table privilege'; end if;
 if nohut_private.integration_runtime_access(k,d,u,s,t,1,'trendyol','read') is not null then raise exception 'unexpected config'; end if;
 r:=nohut_private.integration_runtime_access(k,d,u,s,t,1,'trendyol','save',0,repeat('a',24),repeat('b',64));
 if r->>'saved'<>'true' then raise exception 'save failed'; end if;
 if nohut_private.integration_runtime_access(k,d,u,s,t,1,'trendyol','save',0,repeat('c',24),repeat('d',64))->>'saved'<>'false' then raise exception 'overwrite allowed'; end if;
 if nohut_private.integration_runtime_access(k,d,u,s,t,1,'trendyol','read')->>'ciphertext'<>repeat('b',64) then raise exception 'ciphertext changed'; end if;
 if nohut_private.integration_runtime_access(k,d,u,s,t,1,'google-business','read') is not null then raise exception 'provider isolation failed'; end if;
 if nohut_private.integration_runtime_access(k,d,u,s,t,1,'google-business','save',0,repeat('a',24),repeat('e',64))->>'saved'<>'true' then raise exception 'Google save failed'; end if;
 begin perform nohut_private.integration_runtime_access(repeat('b',64),d,u,s,t,1,'google-business','read');raise exception 'invalid agent allowed';exception when insufficient_privilege then null;end;
 begin perform nohut_private.integration_runtime_access(k,d,u,s,gen_random_uuid(),1,'trendyol','read');raise exception 'wrong tenant allowed';exception when insufficient_privilege then null;end;
 begin perform nohut_private.integration_runtime_access(k,d,u,s,t,1,'trendyol','save',1,repeat('a',24),repeat('b',64));raise exception 'rotation allowed';exception when invalid_parameter_value then null;end;
end $$;
reset role;
rollback;
