-- #105 disposable-only actual authenticated-role wrapper regression.
\set ON_ERROR_STOP on
begin;
do $$
declare
  r uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); u uuid:=gen_random_uuid();
  d uuid:=gen_random_uuid(); old_sid uuid:=gen_random_uuid(); fresh_sid uuid:=gen_random_uuid();
  emp uuid:=gen_random_uuid(); t text;
begin
  insert into nohut_private.restaurants(restaurant_id) values(r);
  insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(r,e);
  insert into nohut_private.sync_checkpoints(restaurant_id,authority_epoch,last_acked_seq,last_acked_revision) values(r,e,10,2);
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template,is_owner)
    values(u,r,'scoped_rpc_owner',1,'Yönetici',true);
  perform nohut_private.enroll_device(u,d,old_sid,'windows','Synthetic');
  t:=(nohut_private.enroll_windows_agent(u,old_sid,d,'aal2',1,d,e))->>'token';
  insert into nohut_private.employees(restaurant_id,employee_id,display_name,active,entity_version,source_revision,updated_at)
    values(r,emp,'Synthetic',true,1,2,now());
  insert into nohut_private.employee_source_ids(restaurant_id,local_id,employee_id) values(r,12,emp);
  insert into auth.sessions(id,user_id,aal,created_at) values(fresh_sid,u,'aal2',clock_timestamp());
  perform set_config('staff_rpc_ci.restaurant',r::text,true);
  perform set_config('staff_rpc_ci.owner',u::text,true);
  perform set_config('staff_rpc_ci.device',d::text,true);
  perform set_config('staff_rpc_ci.session',fresh_sid::text,true);
  perform set_config('staff_rpc_ci.token',t,true);
end $$;
do $$
begin
  if has_function_privilege('anon','public.nohut_verify_existing_staff_first_link_owner(text,uuid)','EXECUTE')
     or has_function_privilege('anon','public.nohut_issue_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[])','EXECUTE')
     or has_function_privilege('service_role','public.nohut_issue_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[])','EXECUTE')
     or has_function_privilege('anon','public.nohut_inspect_existing_staff_first_link(text,uuid,text,integer)','EXECUTE')
     or has_function_privilege('service_role','public.nohut_inspect_existing_staff_first_link(text,uuid,text,integer)','EXECUTE')
     or has_function_privilege('authenticated','nohut_private.verify_staff_first_link_owner(text,uuid)','EXECUTE') then
    raise exception 'staff RPC privilege boundary invalid';
  end if;
end $$;
set local role authenticated;
do $$
declare
  r uuid:=current_setting('staff_rpc_ci.restaurant')::uuid;
  u uuid:=current_setting('staff_rpc_ci.owner')::uuid;
  d uuid:=current_setting('staff_rpc_ci.device')::uuid;
  s uuid:=current_setting('staff_rpc_ci.session')::uuid;
  t text:=current_setting('staff_rpc_ci.token'); result jsonb;
begin
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'aal','aal1')::text,true);
  begin
    perform public.nohut_verify_existing_staff_first_link_owner(t,d);
    raise exception 'aal1 proof accepted';
  exception when insufficient_privilege then null; end;
  begin
    perform public.nohut_issue_existing_staff_first_link(t,d,10,2,'scoped_rpc_staff',12,'Personel',array['tables.view']);
    raise exception 'aal1 issue accepted';
  exception when insufficient_privilege then null; end;
  begin
    perform public.nohut_inspect_existing_staff_first_link(t,d,'scoped_rpc_staff',12);
    raise exception 'aal1 inspection accepted';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'aal','aal2')::text,true);
  result:=public.nohut_inspect_existing_staff_first_link(t,d,'scoped_rpc_staff',12);
  if result is distinct from jsonb_build_object('status','not_found','restaurant_id',r,
      'username','scoped_rpc_staff','pos_employee_id',12,'retry_allowed',false) then
    raise exception 'absent inspection must never authorize retry';
  end if;
  begin
    perform public.nohut_inspect_existing_staff_first_link(t,gen_random_uuid(),'scoped_rpc_staff',12);
    raise exception 'wrong device inspection accepted';
  exception when insufficient_privilege then null; end;
  result:=public.nohut_verify_existing_staff_first_link_owner(t,d);
  if result->>'status' is distinct from 'ok' or result->>'restaurant_id' is distinct from r::text
    or result->>'device_id' is distinct from d::text or result->>'aal' is distinct from 'aal2' then
    raise exception 'scoped proof receipt invalid';
  end if;
  begin
    perform public.nohut_issue_existing_staff_first_link(t,d,9,2,'scoped_rpc_staff',12,'Personel',array['tables.view']);
    raise exception 'wrong checkpoint accepted';
  exception when insufficient_privilege then null; end;
  result:=public.nohut_issue_existing_staff_first_link(t,d,10,2,'scoped_rpc_staff',12,'Personel',array['tables.view']);
  if result->>'invite_id' is null or result->>'code' is null or result->>'username' is distinct from 'scoped_rpc_staff' then
    raise exception 'scoped issuance receipt invalid';
  end if;
  result:=public.nohut_inspect_existing_staff_first_link(t,d,'scoped_rpc_staff',12);
  if result is distinct from jsonb_build_object('status','pending','restaurant_id',r,
      'username','scoped_rpc_staff','pos_employee_id',12,'retry_allowed',false) then
    raise exception 'pending inspection leaked fields or wrong state';
  end if;
  if public.nohut_inspect_existing_staff_first_link(t,d,'other_alias',12)->>'status' is distinct from 'conflict'
    or public.nohut_inspect_existing_staff_first_link(t,d,'scoped_rpc_staff',13)->>'status' is distinct from 'conflict' then
    raise exception 'identity mismatch inspection failed';
  end if;
  begin
    perform public.nohut_issue_existing_staff_first_link(t,d,10,2,'scoped_rpc_staff',12,'Personel',array['tables.view']);
    raise exception 'duplicate scoped issuance accepted';
  exception when unique_violation then null; end;
end $$;
reset role;
do $$
declare r uuid:=current_setting('staff_rpc_ci.restaurant')::uuid;
begin
  if exists(select 1 from nohut_private.sessions where session_id=current_setting('staff_rpc_ci.session')::uuid)
     or (select count(*) from nohut_private.cloud_activation_invites where restaurant_id=r and revoked_at is null)<>1
     or exists(select 1 from nohut_private.app_users where restaurant_id=r and not is_owner) then
    raise exception 'scoped RPC mutated unrelated state';
  end if;
end $$;
-- Exercise state transitions on synthetic fixture only, not a production invite.
do $$
declare
  r uuid:=current_setting('staff_rpc_ci.restaurant')::uuid;
  d uuid:=current_setting('staff_rpc_ci.device')::uuid;
  t text:=current_setting('staff_rpc_ci.token');
begin
  update nohut_private.cloud_activation_invites set failed_attempts=max_attempts where restaurant_id=r;
  if public.nohut_inspect_existing_staff_first_link(t,d,'scoped_rpc_staff',12)->>'status' is distinct from 'locked' then
    raise exception 'locked status missing';
  end if;
  update nohut_private.cloud_activation_invites set created_at=now()-interval '2 days',
    expires_at=now()-interval '1 day' where restaurant_id=r;
  if public.nohut_inspect_existing_staff_first_link(t,d,'scoped_rpc_staff',12)->>'status' is distinct from 'expired' then
    raise exception 'expired status missing';
  end if;
  update nohut_private.cloud_activation_invites set revoked_at=now() where restaurant_id=r;
  if public.nohut_inspect_existing_staff_first_link(t,d,'scoped_rpc_staff',12)->>'status' is distinct from 'revoked' then
    raise exception 'revoked status missing';
  end if;
  if (select count(*) from nohut_private.cloud_activation_invites where restaurant_id=r)<>1 then
    raise exception 'inspection created a new invite';
  end if;
end $$;
rollback;
