-- #105 one-shot fresh-owner proof, synthetic only.
\set ON_ERROR_STOP on
begin;
do $$
declare
  r uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); u uuid:=gen_random_uuid();
  d uuid:=gen_random_uuid(); old_sid uuid:=gen_random_uuid(); fresh_sid uuid:=gen_random_uuid();
  staff uuid:=gen_random_uuid(); t text;
  before_sessions bigint; before_agents bigint;
begin
  insert into nohut_private.restaurants(restaurant_id) values(r);
  insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(r,e);
  insert into nohut_private.sync_checkpoints(restaurant_id,authority_epoch,last_acked_seq,last_acked_revision) values(r,e,10,2);
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template,is_owner)
    values(u,r,'fresh_proof_owner',1,'Yönetici',true),
          (staff,r,'fresh_proof_staff',12,'Personel',false);
  perform nohut_private.enroll_device(u,d,old_sid,'windows','Synthetic');
  t:=(nohut_private.enroll_windows_agent(u,old_sid,d,'aal2',1,d,e))->>'token';
  select count(*) into before_sessions from nohut_private.sessions where user_id=u;
  select count(*) into before_agents from nohut_private.windows_agents where restaurant_id=r;
  insert into auth.sessions(id,user_id,aal,created_at,not_after)
    values(fresh_sid,u,'aal2',clock_timestamp(),null);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',fresh_sid,'aal','aal2')::text,true);
  if nohut_private.verify_staff_first_link_owner(t,d) is distinct from r then
    raise exception 'fresh MFA session proof failed';
  end if;
  if (select count(*) from nohut_private.sessions where user_id=u)<>before_sessions
     or (select count(*) from nohut_private.windows_agents where restaurant_id=r)<>before_agents
     or exists(select 1 from nohut_private.sessions where session_id=fresh_sid)
     or exists(select 1 from nohut_private.cloud_activation_invites where restaurant_id=r) then
    raise exception 'proof mutated session, agent or invitation state';
  end if;
  begin
    perform nohut_private.verify_staff_first_link_owner(t,gen_random_uuid());
    raise exception 'wrong device accepted';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',fresh_sid,'aal','aal1')::text,true);
  begin
    perform nohut_private.verify_staff_first_link_owner(t,d);
    raise exception 'aal1 accepted';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',staff,'session_id',fresh_sid,'aal','aal2')::text,true);
  begin
    perform nohut_private.verify_staff_first_link_owner(t,d);
    raise exception 'nonowner accepted';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',fresh_sid,'aal','aal2')::text,true);
  update auth.sessions set aal='aal1' where id=fresh_sid;
  begin
    perform nohut_private.verify_staff_first_link_owner(t,d);
    raise exception 'provider aal1 accepted';
  exception when insufficient_privilege then null; end;
  update auth.sessions set aal='aal2',created_at=clock_timestamp()-interval '6 minutes' where id=fresh_sid;
  begin
    perform nohut_private.verify_staff_first_link_owner(t,d);
    raise exception 'stale provider session accepted';
  exception when insufficient_privilege then null; end;
  update auth.sessions set created_at=clock_timestamp(),not_after=clock_timestamp()-interval '1 second' where id=fresh_sid;
  begin
    perform nohut_private.verify_staff_first_link_owner(t,d);
    raise exception 'expired provider session accepted';
  exception when insufficient_privilege then null; end;
  update auth.sessions set not_after=null,user_id=staff where id=fresh_sid;
  begin
    perform nohut_private.verify_staff_first_link_owner(t,d);
    raise exception 'wrong provider identity accepted';
  exception when insufficient_privilege then null; end;
  delete from auth.sessions where id=fresh_sid;
  begin
    perform nohut_private.verify_staff_first_link_owner(t,d);
    raise exception 'missing provider session accepted';
  exception when insufficient_privilege then null; end;
  insert into auth.sessions(id,user_id,aal,created_at) values(fresh_sid,u,'aal2',clock_timestamp());
  perform nohut_private.enroll_device(u,d,fresh_sid,'windows','Synthetic');
  update nohut_private.sessions set revoked_at=now() where session_id=fresh_sid;
  begin
    perform nohut_private.verify_staff_first_link_owner(t,d);
    raise exception 'revoked local session accepted';
  exception when insufficient_privilege then null; end;
  delete from nohut_private.sessions where session_id=fresh_sid;
  update nohut_private.devices set revoked_at=now() where device_id=d;
  begin
    perform nohut_private.verify_staff_first_link_owner(t,d);
    raise exception 'revoked Windows device accepted';
  exception when insufficient_privilege then null; end;
  if has_function_privilege('anon','nohut_private.verify_staff_first_link_owner(text,uuid)','EXECUTE')
     or has_function_privilege('authenticated','nohut_private.verify_staff_first_link_owner(text,uuid)','EXECUTE')
     or has_function_privilege('service_role','nohut_private.verify_staff_first_link_owner(text,uuid)','EXECUTE') then
    raise exception 'proof exposed';
  end if;
end $$;
rollback;
