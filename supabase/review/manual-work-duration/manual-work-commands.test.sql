\set ON_ERROR_STOP on
begin;
do $$
declare
  r uuid:=gen_random_uuid(); e uuid:=gen_random_uuid();
  u uuid:=gen_random_uuid(); other_u uuid:=gen_random_uuid();
  d uuid:=gen_random_uuid(); s uuid:=gen_random_uuid();
  od uuid:=gen_random_uuid(); os uuid:=gen_random_uuid();
  q uuid:=gen_random_uuid(); pq uuid:=gen_random_uuid();
  w jsonb:='{"action":"work_save","date":"2026-11-26","start":"05:00","end":"23:00"}';
  p jsonb:='{"action":"plan_save","date":"2026-11-28","start":"22:00","end":"16:00"}';
  bad jsonb;
begin
  perform nohut_private.validate_command_payload('work_save',w);
  perform nohut_private.validate_command_payload('plan_save',p);
  foreach bad in array array[
    w||'{"employeeId":99}'::jsonb, w||'{"breakMinutes":30}'::jsonb,
    w||'{"id":"missing-version"}'::jsonb, w||'{"expectedUpdatedAt":"missing-id"}'::jsonb,
    w||'{"start":"25:00"}'::jsonb, w||'{"action":"clockIn"}'::jsonb
  ] loop
    begin
      perform nohut_private.validate_command_payload('work_save',bad);
      raise exception 'invalid manual payload accepted';
    exception when invalid_parameter_value then null;
    end;
  end loop;
  insert into nohut_private.restaurants(restaurant_id) values(r);
  insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(r,e);
  insert into nohut_private.sync_migrations(restaurant_id,migration_id,authority_epoch,snapshot_revision,snapshot_seq,schema_version,manifest_sha256,status)
    values(r,gen_random_uuid(),e,0,0,1,repeat('a',64),'active');
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template)
    values(u,r,'syntheticmanualself',2,'Personel'),(other_u,r,'syntheticmanualnogrant',3,'Personel');
  insert into nohut_private.user_grants(user_id,operation_id) values(u,'shifts.self');
  perform nohut_private.enroll_device(u,d,s,'personel','Synthetic');
  perform nohut_private.enroll_device(other_u,od,os,'personel','Synthetic');
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'aal','aal1')::text,true);
  set local role authenticated;
  if public.nohut_enqueue_command(d,'personel',1,q,'work_save',w)->>'status' is distinct from 'accepted' then
    raise exception 'manual work not queued'; end if;
  if public.nohut_enqueue_command(d,'personel',1,q,'work_save',w)->>'status' is distinct from 'duplicate' then
    raise exception 'duplicate manual request lost'; end if;
  if public.nohut_enqueue_command(d,'personel',1,q,'work_save',w||'{"end":"22:00"}')->>'status' is distinct from 'conflict' then
    raise exception 'changed payload not refused'; end if;
  if public.nohut_enqueue_command(d,'personel',1,pq,'plan_save',p)->>'status' is distinct from 'accepted' then
    raise exception 'manual plan not queued'; end if;
  begin
    perform public.nohut_enqueue_command(d,'personel',2,gen_random_uuid(),'work_save',w);
    raise exception 'invalid permission revision accepted';
  exception when insufficient_privilege then null; end;
  reset role;
  if (select count(*) from nohut_private.commands where restaurant_id=r)<>2 then
    raise exception 'duplicate or unauthorized command persisted'; end if;
  if exists(select 1 from nohut_private.commands where restaurant_id=r and
      (envelope#>>'{actor,employee_id}' is distinct from '2' or
       envelope->>'operation' is distinct from 'shifts.self')) then
    raise exception 'incorrect actor envelope'; end if;
  if exists(select 1 from nohut_private.shifts where restaurant_id=r) or
     exists(select 1 from nohut_private.shift_plans where restaurant_id=r) then
    raise exception 'queue wrote workforce data before authority execution'; end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',other_u,'session_id',os,'aal','aal1')::text,true);
  set local role authenticated;
  begin
    perform public.nohut_enqueue_command(od,'personel',1,gen_random_uuid(),'work_save',w);
    raise exception 'missing grant accepted';
  exception when insufficient_privilege then null; end;
  reset role;
end $$;
rollback;
