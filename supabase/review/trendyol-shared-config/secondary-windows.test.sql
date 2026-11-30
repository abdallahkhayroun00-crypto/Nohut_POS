-- Synthetic fixture: secondary proof survives retirement of the cashier epoch.
begin;
create table if not exists auth.sessions(id uuid primary key,user_id uuid not null,not_after timestamptz);
do $$
declare t uuid:='71000000-0000-4000-8000-000000000001';u uuid:='72000000-0000-4000-8000-000000000001';d uuid:='73000000-0000-4000-8000-000000000001';d2 uuid:='73000000-0000-4000-8000-000000000002';s uuid:='74000000-0000-4000-8000-000000000001';s2 uuid:='74000000-0000-4000-8000-000000000002';e uuid:='78000000-0000-4000-8000-000000000001';a uuid:='79000000-0000-4000-8000-000000000001';k text:=repeat('a',64);k2 text:=repeat('b',64);
begin
 insert into nohut_private.restaurants(restaurant_id) values(t);
 insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner) values(u,t,'synthetic-owner','Yönetici',true);
 insert into nohut_private.devices(device_id,user_id,client,pin_verifier) values(d,u,'windows','synthetic'),(d2,u,'windows','synthetic');
 insert into auth.sessions(id,user_id,not_after) values(s,u,null),(s2,u,null);
 insert into nohut_private.authority_epochs(restaurant_id,authority_epoch,created_at) values(t,e,now());
 insert into nohut_private.windows_agents(agent_id,restaurant_id,authority_epoch,windows_device_id,token_sha256,created_at,expires_at) values(a,t,e,d,sha256(convert_to(k,'UTF8')),now(),now()+interval '10 minutes');
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'role','authenticated','aal','aal2')::text,true);
 if public.nohut_shared_secondary_approve(d,k,d2,encode(sha256(convert_to(k2,'UTF8')),'hex'))->>'status'<>'ok' then raise exception 'approval failed'; end if;
 insert into nohut_private.trendyol_shared_config(restaurant_id,revision,iv,ciphertext) values(t,1,repeat('a',24),repeat('b',64));
 update nohut_private.authority_epochs set retired_at=now() where authority_epoch=e;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s2,'role','authenticated','aal','aal2')::text,true);
 if public.nohut_shared_secondary_bind(d2,k2)->>'status'<>'ok' then raise exception 'secondary bind failed'; end if;
 if nohut_private.integration_secondary_read(k2,d2,u,s2,t,1,'trendyol')->>'ciphertext'<>repeat('b',64) then raise exception 'secondary read failed'; end if;
 if exists(select 1 from nohut_private.sessions where session_id=s2) then raise exception 'general session created'; end if;
 if nohut_private.integration_secondary_read(k2,d2,u,s2,t,1,'google-business') is not null then raise exception 'wrong provider'; end if;
 begin perform nohut_private.integration_secondary_read(k2,d2,u,s2,gen_random_uuid(),1,'trendyol');raise exception 'wrong tenant';exception when insufficient_privilege then null;end;
 begin perform nohut_private.integration_secondary_read(k,d2,u,s2,t,1,'trendyol');raise exception 'bad token';exception when insufficient_privilege then null;end;
 update nohut_private.integration_secondary_devices set revoked_at=now() where device_id=d2;
 begin perform nohut_private.integration_secondary_read(k2,d2,u,s2,t,1,'trendyol');raise exception 'revocation bypass';exception when insufficient_privilege then null;end;
 if has_function_privilege('authenticated','nohut_private.integration_secondary_read(text,uuid,uuid,uuid,uuid,bigint,text)','execute') then raise exception 'public ciphertext access';end if;
end $$;
rollback;
