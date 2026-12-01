-- #105 synthetic regression, run only after first-link.review.sql.
\set ON_ERROR_STOP on
begin;
do $$
declare
  r uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); u uuid:=gen_random_uuid();
  d uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); employee uuid:=gen_random_uuid();
  other_r uuid:=gen_random_uuid(); other_u uuid:=gen_random_uuid();
  token text; result jsonb; inv uuid;
  fresh_sid uuid:=gen_random_uuid();
begin
  insert into nohut_private.restaurants(restaurant_id) values(r),(other_r);
  insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(r,e);
  insert into nohut_private.sync_checkpoints(restaurant_id,authority_epoch,last_acked_seq,last_acked_revision)
    values(r,e,10,2);
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template,is_owner)
    values(u,r,'syntheticowner',1,'Yönetici',true),
          (other_u,other_r,'global_collision',1,'Yönetici',true);
  perform nohut_private.enroll_device(u,d,s,'windows','Synthetic');
  token:=(nohut_private.enroll_windows_agent(u,s,d,'aal2',1,d,e))->>'token';
  insert into nohut_private.employees(restaurant_id,employee_id,display_name,active,entity_version,source_revision,updated_at)
    values(r,employee,'Synthetic',true,1,2,now());
  insert into nohut_private.employee_source_ids(restaurant_id,local_id,employee_id)
    values(r,12,employee);
  insert into auth.sessions(id,user_id,aal,created_at) values(fresh_sid,u,'aal2',clock_timestamp());
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',fresh_sid,'aal','aal1')::text,true);
  begin
    perform nohut_private.issue_existing_staff_first_link(token,d,10,2,'sample_staff',12,'Personel',array['tables.view']);
    raise exception 'aal1 accepted';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',fresh_sid,'aal','aal2')::text,true);
  update auth.sessions set aal='aal1' where id=fresh_sid;
  begin
    perform nohut_private.issue_existing_staff_first_link(token,d,10,2,'sample_staff',12,'Personel',array['tables.view']);
    raise exception 'first-link accepted downgraded provider session';
  exception when insufficient_privilege then null; end;
  update auth.sessions set aal='aal2',not_after=clock_timestamp()-interval '1 second' where id=fresh_sid;
  begin
    perform nohut_private.issue_existing_staff_first_link(token,d,10,2,'sample_staff',12,'Personel',array['tables.view']);
    raise exception 'first-link accepted expired provider session';
  exception when insufficient_privilege then null; end;
  update auth.sessions set not_after=null where id=fresh_sid;
  begin
    perform nohut_private.issue_existing_staff_first_link(token,gen_random_uuid(),10,2,'sample_staff',12,'Personel',array['tables.view']);
    raise exception 'wrong Windows device accepted';
  exception when insufficient_privilege then null; end;
  begin
    perform nohut_private.issue_existing_staff_first_link(token,d,9,2,'sample_staff',12,'Personel',array['tables.view']);
    raise exception 'stale checkpoint accepted';
  exception when insufficient_privilege then null; end;
  begin
    perform nohut_private.issue_existing_staff_first_link(token,d,10,2,'unknown_staff',13,'Personel',array['tables.view']);
    raise exception 'unsynced employee accepted';
  exception when insufficient_privilege then null; end;
  update nohut_private.employees set active=false where restaurant_id=r and employee_id=employee;
  begin
    perform nohut_private.issue_existing_staff_first_link(token,d,10,2,'sample_staff',12,'Personel',array['tables.view']);
    raise exception 'inactive employee accepted';
  exception when insufficient_privilege then null; end;
  update nohut_private.employees set active=true where restaurant_id=r and employee_id=employee;
  begin
    perform nohut_private.issue_existing_staff_first_link(token,d,10,2,'global_collision',12,'Personel',array['tables.view']);
    raise exception 'cross-restaurant alias collision accepted';
  exception when unique_violation then null; end;
  begin
    perform nohut_private.issue_existing_staff_first_link(token,d,10,2,'sample_staff',12,'Personel',null);
    raise exception 'implicit grants accepted';
  exception when invalid_parameter_value then null; end;
  if exists(select 1 from nohut_private.cloud_activation_invites where restaurant_id=r) then
    raise exception 'refused requests created invites';
  end if;
  result:=nohut_private.issue_existing_staff_first_link(token,d,10,2,'sample_staff',12,'Personel',array['tables.view']);
  inv:=(result->>'invite_id')::uuid;
  if exists(select 1 from nohut_private.sessions where session_id=fresh_sid) then
    raise exception 'first-link registered a persistent Nohut session';
  end if;
  if (result->>'code') !~ '^[A-Z0-9]{6}$'
     or not exists(select 1 from nohut_private.cloud_activation_invites
       where invite_id=inv and pos_employee_id=12 and grants=array['tables.view']::text[]
         and revoked_at is null) then
    raise exception 'first link receipt or explicit grants incorrect';
  end if;
  begin
    perform nohut_private.issue_existing_staff_first_link(token,d,10,2,'sample_staff',12,'Personel',array['tables.view']);
    raise exception 'duplicate issuance accepted';
  exception when unique_violation then null; end;
  if not exists(select 1 from nohut_private.cloud_activation_invites
    where invite_id=inv and revoked_at is null) then raise exception 'original invite was modified'; end if;
  update nohut_private.cloud_activation_invites set revoked_at=now() where invite_id=inv;
  begin
    perform nohut_private.issue_existing_staff_first_link(token,d,10,2,'different_staff',12,'Personel',array['tables.view']);
    raise exception 'historical invite bypassed';
  exception when unique_violation then null; end;
  if (select count(*) from nohut_private.cloud_activation_invites where restaurant_id=r)<>1 then
    raise exception 'duplicate historical invite';
  end if;
  if exists(select 1 from nohut_private.app_users where restaurant_id=r and pos_employee_id=12) then
    raise exception 'account created before employee activation';
  end if;
  if has_function_privilege('anon','nohut_private.issue_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[])','EXECUTE')
     or has_function_privilege('authenticated','nohut_private.issue_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[])','EXECUTE')
     or has_function_privilege('service_role','nohut_private.issue_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[])','EXECUTE') then
    raise exception 'review-only function directly exposed';
  end if;
end $$;
rollback;
