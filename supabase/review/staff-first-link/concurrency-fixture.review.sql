-- Disposable CI only. Synthetic fixture is committed to allow two connections.
\set ON_ERROR_STOP on
create schema staff_first_link_ci;
create table staff_first_link_ci.fixture (
  label text primary key, restaurant uuid not null, owner_id uuid not null,
  device_id uuid not null, session_id uuid not null, token text not null
);
revoke all on schema staff_first_link_ci from public,anon,authenticated,service_role;
revoke all on table staff_first_link_ci.fixture from public,anon,authenticated,service_role;
do $$
declare label text; r uuid; e uuid; u uuid; d uuid; s uuid; emp uuid; t text;
begin
  foreach label in array array['A','B'] loop
    r:=gen_random_uuid(); e:=gen_random_uuid(); u:=gen_random_uuid();
    d:=gen_random_uuid(); s:=gen_random_uuid(); emp:=gen_random_uuid();
    insert into nohut_private.restaurants(restaurant_id) values(r);
    insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(r,e);
    insert into nohut_private.sync_checkpoints(restaurant_id,authority_epoch,last_acked_seq,last_acked_revision)
      values(r,e,10,2);
    insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template,is_owner)
      values(u,r,'staff_ci_owner_'||lower(label),1,'Yönetici',true);
    perform nohut_private.enroll_device(u,d,s,'windows','Synthetic');
    t:=(nohut_private.enroll_windows_agent(u,s,d,'aal2',1,d,e))->>'token';
    insert into nohut_private.employees(restaurant_id,employee_id,display_name,active,entity_version,source_revision,updated_at)
      values(r,emp,'Synthetic',true,1,2,now());
    insert into nohut_private.employee_source_ids(restaurant_id,local_id,employee_id) values(r,12,emp);
    -- Simulate a new provider MFA sign-in, not a re-used Nohut session.
    s:=gen_random_uuid();
    insert into auth.sessions(id,user_id,aal,created_at) values(s,u,'aal2',clock_timestamp());
    insert into staff_first_link_ci.fixture values(label,r,u,d,s,t);
  end loop;
end $$;
-- Return only a classification, never a token, invite code or raw receipt.
create function staff_first_link_ci.attempt(p_label text,p_alias text) returns text
language plpgsql security invoker set search_path='' as $$
declare f staff_first_link_ci.fixture%rowtype; receipt jsonb;
begin
  select * into strict f from staff_first_link_ci.fixture where label=p_label;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',f.owner_id,'session_id',f.session_id,'aal','aal2')::text,true);
  receipt:=nohut_private.issue_existing_staff_first_link(f.token,f.device_id,10,2,p_alias,12,'Personel',array['tables.view']);
  if receipt->>'invite_id' is null then raise exception 'missing receipt'; end if;
  return 'issued';
exception when unique_violation then return 'duplicate';
  when lock_not_available then return 'busy';
end $$;
revoke all on function staff_first_link_ci.attempt(text,text) from public,anon,authenticated,service_role;
