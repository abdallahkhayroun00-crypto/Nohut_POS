-- Disposable synthetic PostgreSQL test only. No real provider credentials.
begin;
create table if not exists auth.sessions(id uuid primary key,user_id uuid not null,not_after timestamptz);
do $$
declare
 t uuid:='71000000-0000-4000-8000-000000000001';
 u uuid:='72000000-0000-4000-8000-000000000001';
 d uuid:='73000000-0000-4000-8000-000000000001';
 s uuid:='74000000-0000-4000-8000-000000000001';
 e uuid:='78000000-0000-4000-8000-000000000001';
 a uuid:='79000000-0000-4000-8000-000000000001';
 token text:=repeat('a',64);
begin
 insert into nohut_private.restaurants(restaurant_id) values(t);
 insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner) values(u,t,'synthetic-owner','Yönetici',true);
 insert into nohut_private.devices(device_id,user_id,client,pin_verifier) values(d,u,'windows','synthetic-only');
 insert into auth.sessions(id,user_id,not_after) values(s,u,null);
 insert into nohut_private.authority_epochs(restaurant_id,authority_epoch,created_at) values(t,e,now());
 insert into nohut_private.windows_agents(agent_id,restaurant_id,authority_epoch,windows_device_id,token_sha256,created_at,expires_at)
 values(a,t,e,d,sha256(convert_to(token,'UTF8')),now(),now()+interval '10 minutes');
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'role','authenticated','aal','aal1')::text,true);
 begin perform public.nohut_shared_integration_bind(d,token); raise exception 'aal1 accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'role','authenticated','aal','aal2')::text,true);
 begin perform public.nohut_shared_integration_bind(d,repeat('b',64)); raise exception 'invalid agent accepted'; exception when insufficient_privilege then null; end;
 if public.nohut_shared_integration_bind(d,token)->>'status'<>'ok' then raise exception 'fresh bind failed'; end if;
 if public.nohut_shared_integration_bind(d,token)->>'status'<>'ok' then raise exception 'bind replay failed'; end if;
 if exists(select 1 from nohut_private.sessions where session_id=s) then raise exception 'general POS session created'; end if;
 if has_function_privilege('authenticated','public.nohut_shared_integration_bind(uuid,text)','execute') then raise exception 'premature public grant'; end if;
 if not nohut_private.shared_integration_owner_guard(token,d,u,s,t,1) then raise exception 'valid owner rejected'; end if;
 if nohut_private.shared_integration_owner_guard(repeat('b',64),d,u,s,t,1) then raise exception 'bad agent'; end if;
 if nohut_private.shared_integration_owner_guard(token,gen_random_uuid(),u,s,t,1) then raise exception 'bad device'; end if;
 if nohut_private.shared_integration_owner_guard(token,d,u,s,gen_random_uuid(),1) then raise exception 'cross tenant'; end if;
 if nohut_private.shared_integration_owner_guard(token,d,u,s,t,2) then raise exception 'stale permissions'; end if;
 update nohut_private.integration_owner_sessions set expires_at=now()-interval '1 minute' where session_id=s;
 if nohut_private.shared_integration_owner_guard(token,d,u,s,t,1) then raise exception 'expired integration session'; end if;
 update nohut_private.integration_owner_sessions set expires_at=now()+interval '10 minutes' where session_id=s;
 update auth.sessions set not_after=now()-interval '1 minute' where id=s;
 if nohut_private.shared_integration_owner_guard(token,d,u,s,t,1) then raise exception 'expired provider session'; end if;
 update auth.sessions set not_after=null where id=s;
 update nohut_private.integration_owner_sessions set revoked_at=now() where session_id=s;
 if nohut_private.shared_integration_owner_guard(token,d,u,s,t,1) then raise exception 'revoked session'; end if;
 begin perform public.nohut_shared_integration_bind(d,token); raise exception 'revoked bind restored'; exception when insufficient_privilege then null; end;
 update nohut_private.integration_owner_sessions set revoked_at=null where session_id=s;
 update nohut_private.devices set revoked_at=now() where device_id=d;
 if nohut_private.shared_integration_owner_guard(token,d,u,s,t,1) then raise exception 'revoked device'; end if;
 update nohut_private.devices set revoked_at=null where device_id=d;
 update nohut_private.windows_agents set revoked_at=now() where agent_id=a;
 if nohut_private.shared_integration_owner_guard(token,d,u,s,t,1) then raise exception 'revoked agent'; end if;
 if has_function_privilege('authenticated','nohut_private.shared_integration_owner_guard(text,uuid,uuid,uuid,uuid,bigint)','execute') then raise exception 'public guard'; end if;
end $$;
rollback;
