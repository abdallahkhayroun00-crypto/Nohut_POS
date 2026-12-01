-- Disposable PostgreSQL only. Explicit renewal does not reset accounts.
\set ON_ERROR_STOP on
begin;
do $$
declare
  r uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); u uuid:=gen_random_uuid();
  d uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid(); fresh_sid uuid:=gen_random_uuid();
  emp uuid:=gen_random_uuid(); t text; first_receipt jsonb; next_receipt jsonb;
  old_id uuid; new_id uuid; old_verifier text; preview jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values(r);
  insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(r,e);
  insert into nohut_private.sync_checkpoints(restaurant_id,authority_epoch,last_acked_seq,last_acked_revision) values(r,e,10,2);
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template,is_owner)
    values(u,r,'renew_ci_owner',1,'Yönetici',true);
  perform nohut_private.enroll_device(u,d,sid,'windows','Synthetic');
  t:=(nohut_private.enroll_windows_agent(u,sid,d,'aal2',1,d,e))->>'token';
  insert into nohut_private.employees(restaurant_id,employee_id,display_name,active,entity_version,source_revision,updated_at)
    values(r,emp,'Synthetic',true,1,2,now());
  insert into nohut_private.employee_source_ids(restaurant_id,local_id,employee_id) values(r,12,emp);
  insert into auth.sessions(id,user_id,aal,created_at) values(fresh_sid,u,'aal2',clock_timestamp());
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',fresh_sid,'aal','aal2')::text,true);
  first_receipt:=nohut_private.issue_existing_staff_first_link(t,d,10,2,'renew_ci_staff',12,'Personel',array['tables.view']);
  old_id:=(first_receipt->>'invite_id')::uuid;
  preview:=public.nohut_preview_existing_staff_invite_renewal(t,d,'renew_ci_staff',12,'Personel',array['tables.view']);
  if preview is distinct from jsonb_build_object('status','confirmation_required','restaurant_id',r,
    'username','renew_ci_staff','pos_employee_id',12,'expected_invite_id',old_id,
    'invite_state','pending','retry_allowed',false) then
    raise exception 'preview response incorrect or leaked fields';
  end if;
  begin
    perform public.nohut_preview_existing_staff_invite_renewal(t,d,'renew_ci_staff',12,'Personel',array['orders.create']);
    raise exception 'preview accepted changed grants';
  exception when insufficient_privilege then null; end;
  begin
    perform public.nohut_preview_existing_staff_invite_renewal(t,d,'other_alias',12,'Personel',array['tables.view']);
    raise exception 'preview accepted alias mismatch';
  exception when unique_violation then null; end;
  select code_verifier into old_verifier from nohut_private.cloud_activation_invites where invite_id=old_id;
  begin
    perform nohut_private.renew_existing_staff_first_link(t,d,10,2,'renew_ci_staff',12,'Personel',array['tables.view'],old_id,false);
    raise exception 'renewal accepted without confirmation';
  exception when invalid_parameter_value then null; end;
  begin
    perform nohut_private.renew_existing_staff_first_link(t,d,10,2,'renew_ci_staff',12,'Personel',array['orders.create'],old_id,true);
    raise exception 'renewal changed grants';
  exception when insufficient_privilege then null; end;
  begin
    perform nohut_private.renew_existing_staff_first_link(t,d,9,2,'renew_ci_staff',12,'Personel',array['tables.view'],old_id,true);
    raise exception 'renewal accepted stale checkpoint';
  exception when insufficient_privilege then null; end;
  begin
    perform nohut_private.renew_existing_staff_first_link(t,d,10,2,'different_alias',12,'Personel',array['tables.view'],old_id,true);
    raise exception 'renewal changed alias';
  exception when unique_violation then null; end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',fresh_sid,'aal','aal1')::text,true);
  begin
    perform nohut_private.renew_existing_staff_first_link(t,d,10,2,'renew_ci_staff',12,'Personel',array['tables.view'],old_id,true);
    raise exception 'renewal accepted aal1';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',fresh_sid,'aal','aal2')::text,true);
  if (select count(*) from nohut_private.cloud_activation_invites where restaurant_id=r)<>1
    or not exists(select 1 from nohut_private.cloud_activation_invites where invite_id=old_id and revoked_at is null) then
    raise exception 'refused renewal changed invitation';
  end if;
  insert into nohut_private.cloud_activation_attempts(restaurant_id,username,succeeded) values(r,'renew_ci_staff',false);
  next_receipt:=nohut_private.renew_existing_staff_first_link(t,d,10,2,'renew_ci_staff',12,'Personel',array['tables.view'],old_id,true);
  new_id:=(next_receipt->>'invite_id')::uuid;
  if new_id is null or new_id=old_id or next_receipt->>'code'=first_receipt->>'code'
    or not exists(select 1 from nohut_private.cloud_activation_invites where invite_id=old_id
      and revoked_at is not null and code_verifier=old_verifier)
    or not exists(select 1 from nohut_private.cloud_activation_invites where invite_id=new_id
      and revoked_at is null and consumed_at is null and pos_employee_id=12 and grants=array['tables.view']::text[]
      and extensions.crypt(next_receipt->>'code',code_verifier)=code_verifier)
    or (select count(*) from nohut_private.cloud_activation_attempts where restaurant_id=r)<>1 then
    raise exception 'renewal failed to preserve identity, old row or throttle history';
  end if;
  preview:=public.nohut_preview_existing_staff_invite_renewal(t,d,'renew_ci_staff',12,'Personel',array['tables.view']);
  if preview->>'expected_invite_id' is distinct from new_id::text
     or public.nohut_inspect_existing_staff_first_link(t,d,'renew_ci_staff',12)->>'status' is distinct from 'pending' then
    raise exception 'revoked generation incorrectly blocks inspection or preview';
  end if;
  -- Lost acknowledgement: repeating the exact old request is refused.
  begin
    perform nohut_private.renew_existing_staff_first_link(t,d,10,2,'renew_ci_staff',12,'Personel',array['tables.view'],old_id,true);
    raise exception 'stale renewal replaced current generation';
  exception when unique_violation then null; end;
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template,is_owner)
    values(gen_random_uuid(),r,'renew_ci_staff',12,'Personel',false);
  begin
    perform nohut_private.renew_existing_staff_first_link(t,d,10,2,'renew_ci_staff',12,'Personel',array['tables.view'],new_id,true);
    raise exception 'existing cloud account renewal accepted';
  exception when unique_violation then null; end;
  begin
    perform public.nohut_preview_existing_staff_invite_renewal(t,d,'renew_ci_staff',12,'Personel',array['tables.view']);
    raise exception 'preview accepted existing account';
  exception when unique_violation then null; end;
  if (select count(*) from nohut_private.cloud_activation_invites where restaurant_id=r)<>2
     or (select count(*) from nohut_private.cloud_activation_invites where restaurant_id=r and revoked_at is null)<>1
     or not exists(select 1 from nohut_private.security_audit where restaurant_id=r and action='cloud_invite.renewed'
       and detail->>'previous_invite_id'=old_id::text and detail->>'invite_id'=new_id::text
       and not (detail ? 'code') and not (detail ? 'code_verifier')) then
    raise exception 'renewal audit or generation invariant failed';
  end if;
  if has_function_privilege('anon','public.nohut_preview_existing_staff_invite_renewal(text,uuid,text,integer,text,text[])','EXECUTE')
     or has_function_privilege('service_role','public.nohut_preview_existing_staff_invite_renewal(text,uuid,text,integer,text,text[])','EXECUTE') then
    raise exception 'preview exposed outside authenticated role';
  end if;
  if has_function_privilege('authenticated','nohut_private.renew_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[],uuid,boolean)','EXECUTE')
     or has_function_privilege('anon','nohut_private.renew_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[],uuid,boolean)','EXECUTE')
     or has_function_privilege('service_role','nohut_private.renew_existing_staff_first_link(text,uuid,bigint,bigint,text,integer,text,text[],uuid,boolean)','EXECUTE') then
    raise exception 'private renewal exposed';
  end if;
end $$;
rollback;
