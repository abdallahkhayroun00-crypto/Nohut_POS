\set ON_ERROR_STOP on
begin;
insert into nohut_private.restaurants(restaurant_id) values ('f1000000-0000-4000-8000-000000000001');
insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner)
values ('f1000000-0000-4000-8000-000000000002','f1000000-0000-4000-8000-000000000001','syntheticowner','Yönetici',true);
do $$
declare
  o uuid := 'f1000000-0000-4000-8000-000000000002';
  d uuid := 'f1000000-0000-4000-8000-000000000004';
  s uuid := 'f1000000-0000-4000-8000-000000000005';
  c text := repeat('a',64);
  other text := repeat('b',64);
begin
  if has_function_privilege('authenticated','public.nohut_provision_owner_pin_entry(uuid,uuid,uuid,text,text)','EXECUTE')
    or has_function_privilege('anon','public.nohut_check_owner_pin_entry(uuid,text)','EXECUTE')
    or has_function_privilege('authenticated','public.nohut_check_owner_pin_entry(uuid,text)','EXECUTE')
    or not has_function_privilege('service_role','public.nohut_check_owner_pin_entry(uuid,text)','EXECUTE')
    or has_table_privilege('service_role','nohut_private.owner_pin_entry_credentials','SELECT')
  then raise exception 'unsafe credential grants'; end if;
  if public.nohut_provision_owner_pin_entry(o,s,d,'58291',c) <> 'refused'
  then raise exception 'untrusted bootstrap'; end if;
  perform nohut_private.enroll_device(o,d,s,'yonetici','Synthetic');
  perform nohut_private.set_pin(o,d,s,'58291');
  if public.nohut_provision_owner_pin_entry(o,s,d,'83924',c) <> 'refused'
  then raise exception 'wrong legacy PIN accepted'; end if;
  if public.nohut_provision_owner_pin_entry(o,s,d,'58291',c) <> 'provisioned'
  then raise exception 'valid migration refused'; end if;
  if public.nohut_provision_owner_pin_entry(o,s,d,'58291',other) <> 'already_provisioned'
  then raise exception 'credential overwrite accepted'; end if;
  if exists (select 1 from nohut_private.owner_pin_entry_credentials where verifier=c)
  then raise exception 'raw credential stored'; end if;
  if public.nohut_check_owner_pin_entry(o,other) <> 'refused'
    or public.nohut_check_owner_pin_entry(o,c) <> 'verified'
  then raise exception 'credential mismatch'; end if;
  for i in 1..3 loop
    if public.nohut_check_owner_pin_entry(o,other) <> 'refused'
    then raise exception 'invalid candidate accepted'; end if;
  end loop;
  if public.nohut_check_owner_pin_entry(o,c) <> 'refused'
  then raise exception 'budget bypass'; end if;
  if (select short_count from nohut_private.owner_pin_entry_budget where user_id=o) <> 5
  then raise exception 'attempt not persisted'; end if;
  update nohut_private.app_users set active=false where user_id=o;
  if public.nohut_check_owner_pin_entry(o,c) <> 'refused'
  then raise exception 'inactive owner accepted'; end if;
  if (select count(*) from nohut_private.sessions where user_id=o) <> 1
     or (select count(*) from nohut_private.devices where user_id=o) <> 1
  then raise exception 'verification created session or device'; end if;
end $$;
rollback;
