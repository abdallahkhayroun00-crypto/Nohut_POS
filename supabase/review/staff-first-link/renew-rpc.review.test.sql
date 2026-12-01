-- Disposable CI only: exercise the real authenticated role and wrapper.
\set ON_ERROR_STOP on
begin;
do $$
declare
  r uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); u uuid:=gen_random_uuid();
  d uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid(); fresh_sid uuid:=gen_random_uuid();
  emp uuid:=gen_random_uuid(); t text; receipt jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values(r);
  insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(r,e);
  insert into nohut_private.sync_checkpoints(restaurant_id,authority_epoch,last_acked_seq,last_acked_revision) values(r,e,10,2);
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template,is_owner)
    values(u,r,'renew_rpc_owner',1,'Yönetici',true);
  perform nohut_private.enroll_device(u,d,sid,'windows','Synthetic');
  t:=(nohut_private.enroll_windows_agent(u,sid,d,'aal2',1,d,e))->>'token';
  insert into nohut_private.employees(restaurant_id,employee_id,display_name,active,entity_version,source_revision,updated_at)
    values(r,emp,'Synthetic',true,1,2,now());
  insert into nohut_private.employee_source_ids(restaurant_id,local_id,employee_id) values(r,12,emp);
  insert into auth.sessions(id,user_id,aal,created_at) values(fresh_sid,u,'aal2',clock_timestamp());
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',fresh_sid,'aal','aal2')::text,true);
  receipt:=nohut_private.issue_existing_staff_first_link(t,d,10,2,'renew_rpc_staff',12,'Personel',array['tables.view']);
  perform set_config('renew_rpc_ci.owner',u::text,true);
  perform set_config('renew_rpc_ci.restaurant',r::text,true);
  perform set_config('renew_rpc_ci.device',d::text,true);
  perform set_config('renew_rpc_ci.session',fresh_sid::text,true);
  perform set_config('renew_rpc_ci.token',t,true);
  perform set_config('renew_rpc_ci.old_id',receipt->>'invite_id',true);
  if has_function_privilege('anon','public.nohut_renew_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[],uuid,boolean)','EXECUTE')
    or has_function_privilege('service_role','public.nohut_renew_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[],uuid,boolean)','EXECUTE')
    or not has_function_privilege('authenticated','public.nohut_renew_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[],uuid,boolean)','EXECUTE') then
    raise exception 'renewal RPC ACL invalid';
  end if;
end $$;
set local role authenticated;
do $$
declare
  u uuid:=current_setting('renew_rpc_ci.owner')::uuid;
  r uuid:=current_setting('renew_rpc_ci.restaurant')::uuid;
  d uuid:=current_setting('renew_rpc_ci.device')::uuid;
  s uuid:=current_setting('renew_rpc_ci.session')::uuid;
  t text:=current_setting('renew_rpc_ci.token');
  old_id uuid:=current_setting('renew_rpc_ci.old_id')::uuid;
  preview jsonb; receipt jsonb;
begin
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'aal','aal1')::text,true);
  begin
    perform public.nohut_renew_existing_staff_first_link(t,d,10,2,'renew_rpc_staff',12,'Personel',array['tables.view'],old_id,true);
    raise exception 'RPC accepted aal1';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'aal','aal2')::text,true);
  preview:=public.nohut_preview_existing_staff_invite_renewal(t,d,'renew_rpc_staff',12,'Personel',array['tables.view']);
  if preview->>'expected_invite_id' is distinct from old_id::text then
    raise exception 'authenticated preview generation mismatch';
  end if;
  begin
    perform public.nohut_renew_existing_staff_first_link(t,d,10,2,'renew_rpc_staff',12,'Personel',array['tables.view'],old_id,false);
    raise exception 'RPC accepted unconfirmed renewal';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.nohut_renew_existing_staff_first_link(t,gen_random_uuid(),10,2,'renew_rpc_staff',12,'Personel',array['tables.view'],old_id,true);
    raise exception 'RPC accepted wrong device';
  exception when insufficient_privilege then null; end;
  receipt:=public.nohut_renew_existing_staff_first_link(t,d,10,2,'renew_rpc_staff',12,'Personel',array['tables.view'],old_id,true);
  if receipt->>'invite_id' is null or receipt->>'invite_id'=old_id::text
    or receipt->>'username' is distinct from 'renew_rpc_staff'
    or receipt->>'code' is null then raise exception 'RPC receipt invalid'; end if;
  begin
    perform public.nohut_renew_existing_staff_first_link(t,d,10,2,'renew_rpc_staff',12,'Personel',array['tables.view'],old_id,true);
    raise exception 'RPC repeated stale generation';
  exception when unique_violation then null; end;
end $$;
reset role;
do $$
declare r uuid:=current_setting('renew_rpc_ci.restaurant')::uuid;
begin
  if (select count(*) from nohut_private.cloud_activation_invites where restaurant_id=r)<>2
    or (select count(*) from nohut_private.cloud_activation_invites where restaurant_id=r and revoked_at is null)<>1
    or exists(select 1 from nohut_private.app_users where restaurant_id=r and not is_owner)
    or exists(select 1 from nohut_private.sessions where session_id=current_setting('renew_rpc_ci.session')::uuid) then
    raise exception 'renewal RPC changed unrelated state';
  end if;
end $$;
rollback;
