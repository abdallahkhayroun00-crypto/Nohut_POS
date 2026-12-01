\set ON_ERROR_STOP on
begin;
insert into nohut_private.restaurants(restaurant_id) values
 ('f1000000-0000-4000-8000-000000000001');
insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner)
values ('f1000000-0000-4000-8000-000000000002','f1000000-0000-4000-8000-000000000001','syntheticowner','Yönetici',true),
       ('f1000000-0000-4000-8000-000000000003','f1000000-0000-4000-8000-000000000001','syntheticstaff','Personel',false);
do $$
declare
  o uuid := 'f1000000-0000-4000-8000-000000000002';
  s uuid := 'f1000000-0000-4000-8000-000000000003';
begin
  if has_function_privilege('anon','public.nohut_reserve_owner_pin_entry(uuid)','EXECUTE')
     or has_function_privilege('authenticated','public.nohut_reserve_owner_pin_entry(uuid)','EXECUTE')
     or not has_function_privilege('service_role','public.nohut_reserve_owner_pin_entry(uuid)','EXECUTE')
     or has_table_privilege('service_role','nohut_private.owner_pin_entry_budget','UPDATE')
     or has_table_privilege('authenticated','nohut_private.owner_pin_entry_budget','SELECT')
  then raise exception 'unsafe grants'; end if;
  if public.nohut_reserve_owner_pin_entry(s) or public.nohut_reserve_owner_pin_entry(null)
  then raise exception 'non-owner reservation'; end if;
  for i in 1..5 loop
    if not public.nohut_reserve_owner_pin_entry(o) then raise exception 'premature short lock'; end if;
  end loop;
  if public.nohut_reserve_owner_pin_entry(o) then raise exception 'short limit bypass'; end if;
  update nohut_private.owner_pin_entry_budget set short_start=clock_timestamp()-interval '16 minutes' where user_id=o;
  for i in 1..5 loop
    if not public.nohut_reserve_owner_pin_entry(o) then raise exception 'premature daily lock'; end if;
  end loop;
  update nohut_private.owner_pin_entry_budget set short_start=clock_timestamp()-interval '16 minutes' where user_id=o;
  if public.nohut_reserve_owner_pin_entry(o) then raise exception 'daily limit bypass'; end if;
  update nohut_private.owner_pin_entry_budget set day_start=clock_timestamp()-interval '25 hours' where user_id=o;
  if not public.nohut_reserve_owner_pin_entry(o) then raise exception 'expired budget not reset'; end if;
  update nohut_private.app_users set active=false where user_id=o;
  if public.nohut_reserve_owner_pin_entry(o) then raise exception 'inactive owner accepted'; end if;
end $$;
rollback;
