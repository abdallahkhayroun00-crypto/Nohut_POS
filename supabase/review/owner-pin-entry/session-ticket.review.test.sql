\set ON_ERROR_STOP on
begin;
insert into nohut_private.restaurants(restaurant_id) values ('f1000000-0000-4000-8000-000000000001');
insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner)
values ('f1000000-0000-4000-8000-000000000002','f1000000-0000-4000-8000-000000000001','syntheticowner','Yönetici',true),
       ('f1000000-0000-4000-8000-000000000003','f1000000-0000-4000-8000-000000000001','syntheticstaff','Personel',false);
do $$
declare
  o uuid := 'f1000000-0000-4000-8000-000000000002';
  staff uuid := 'f1000000-0000-4000-8000-000000000003';
  d uuid := 'f1000000-0000-4000-8000-000000000004';
  s uuid := 'f1000000-0000-4000-8000-000000000005';
  nd uuid := gen_random_uuid();
  ns uuid := gen_random_uuid();
  foreign_device uuid := gen_random_uuid();
  revoked_device uuid := gen_random_uuid();
  c text := repeat('a',64);
  t uuid;
  expired uuid;
begin
  if has_function_privilege('authenticated','public.nohut_begin_owner_pin_enrollment(uuid,uuid,text)','EXECUTE')
    or has_function_privilege('anon','public.nohut_finish_owner_pin_enrollment(uuid,uuid,uuid,uuid,text)','EXECUTE')
    or has_function_privilege('authenticated','public.nohut_finish_owner_pin_enrollment(uuid,uuid,uuid,uuid,text)','EXECUTE')
    or not has_function_privilege('service_role','public.nohut_finish_owner_pin_enrollment(uuid,uuid,uuid,uuid,text)','EXECUTE')
  then raise exception 'unsafe grants'; end if;
  perform nohut_private.enroll_device(o,d,s,'yonetici','Synthetic');
  perform nohut_private.set_pin(o,d,s,'58291');
  if public.nohut_provision_owner_pin_entry(o,s,d,'58291',c)<>'provisioned'
  then raise exception 'bootstrap failed'; end if;
  if public.nohut_begin_owner_pin_enrollment(o,nd,repeat('b',64)) is not null
  then raise exception 'wrong PIN issued ticket'; end if;
  perform nohut_private.enroll_device(staff,foreign_device,gen_random_uuid(),'personel','Synthetic');
  if public.nohut_begin_owner_pin_enrollment(o,foreign_device,c) is not null
  then raise exception 'foreign device accepted'; end if;
  perform nohut_private.enroll_device(o,revoked_device,gen_random_uuid(),'yonetici','Synthetic');
  update nohut_private.devices set revoked_at=now() where device_id=revoked_device;
  if public.nohut_begin_owner_pin_enrollment(o,revoked_device,c) is not null
  then raise exception 'revoked device accepted'; end if;
  expired := public.nohut_begin_owner_pin_enrollment(o,nd,c);
  if expired is null then raise exception 'ticket missing'; end if;
  update nohut_private.owner_pin_enrollment_tickets set expires_at=clock_timestamp()-interval '1 second' where ticket_id=expired;
  if public.nohut_finish_owner_pin_enrollment(expired,o,nd,ns,'58291')<>'refused'
  then raise exception 'expired ticket accepted'; end if;
  t := public.nohut_begin_owner_pin_enrollment(o,nd,c);
  if t is null then raise exception 'valid ticket missing'; end if;
  if public.nohut_finish_owner_pin_enrollment(t,staff,nd,ns,'58291')<>'refused'
     or public.nohut_finish_owner_pin_enrollment(t,o,gen_random_uuid(),ns,'58291')<>'refused'
  then raise exception 'ticket misbinding'; end if;
  if public.nohut_finish_owner_pin_enrollment(t,o,nd,ns,'58291')<>'enrolled'
  then raise exception 'enrollment failed'; end if;
  if public.nohut_finish_owner_pin_enrollment(t,o,nd,gen_random_uuid(),'58291')<>'refused'
  then raise exception 'ticket replay'; end if;
  if nohut_private.session_status(o,ns,nd,'yonetici')<>'ok'
     or nohut_private.verify_pin(o,nd,'58291')<>'ok'
     or nohut_private.session_status(o,ns,nd,'windows')='ok'
  then raise exception 'wrong device/session scope'; end if;
  -- A genuine provider claim and the consumed ticket must bind the same session.
  perform set_config('request.jwt.claims',jsonb_build_object('sub',o,'session_id',ns,'aal','aal1')::text,true);
  if public.nohut_owner_pin_session_status(nd)<>'pin_session'
     or public.nohut_owner_pin_session_status(d)<>'refused'
  then raise exception 'PIN session provenance mismatch'; end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',o,'session_id',s,'aal','aal1')::text,true);
  if public.nohut_owner_pin_session_status(d)<>'refused'
  then raise exception 'legacy session falsely marked as PIN-enrolled'; end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',staff,'session_id',ns,'aal','aal1')::text,true);
  if public.nohut_owner_pin_session_status(nd)<>'refused'
  then raise exception 'foreign user accepted'; end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',o,'session_id',ns,'aal','aal1')::text,true);
  update nohut_private.sessions set revoked_at=now() where session_id=ns;
  if public.nohut_owner_pin_session_status(nd)<>'refused'
  then raise exception 'revoked PIN session accepted'; end if;
  begin
    perform nohut_private.require_owner(o,'aal1');
    raise exception 'PIN session elevated to aal2';
  exception when insufficient_privilege then null;
  end;
end $$;
rollback;
