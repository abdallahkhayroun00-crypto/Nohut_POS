\set ON_ERROR_STOP on
begin;
insert into nohut_private.restaurants(restaurant_id) values ('f1000000-0000-4000-8000-000000000001');
insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner)
values ('f1000000-0000-4000-8000-000000000002','f1000000-0000-4000-8000-000000000001','syntheticowner','Yönetici',true),
       ('f1000000-0000-4000-8000-000000000003','f1000000-0000-4000-8000-000000000001','syntheticstaff','Personel',false);
do $$
declare
 o uuid:='f1000000-0000-4000-8000-000000000002';
 staff uuid:='f1000000-0000-4000-8000-000000000003';
 d uuid:=gen_random_uuid(); s uuid:=gen_random_uuid();
 wd uuid:=gen_random_uuid(); ws uuid:=gen_random_uuid();
 sd uuid:=gen_random_uuid(); ss uuid:=gen_random_uuid();
 nd uuid:=gen_random_uuid(); ns uuid:=gen_random_uuid();
 old_pin text:=repeat('a',64); old_key text:=repeat('b',64);
 new_pin text:=repeat('c',64); new_key text:=repeat('d',64);
 t uuid;
begin
 if has_function_privilege('authenticated','public.nohut_recover_owner_pin_entry(uuid,text,text,text)','EXECUTE')
 or has_function_privilege('anon','public.nohut_provision_owner_pin_recovery(uuid,uuid,uuid,text,text)','EXECUTE')
 or has_table_privilege('service_role','nohut_private.owner_pin_recovery','SELECT')
 then raise exception 'unsafe recovery grants'; end if;
 perform nohut_private.enroll_device(o,d,s,'yonetici','Synthetic');
 perform nohut_private.set_pin(o,d,s,'58291');
 perform nohut_private.enroll_device(o,wd,ws,'windows','Synthetic Windows');
 perform nohut_private.enroll_device(staff,sd,ss,'personel','Synthetic staff');
 if public.nohut_provision_owner_pin_entry(o,s,d,'58291',old_pin)<>'provisioned'
 then raise exception 'bootstrap failed'; end if;
 if public.nohut_provision_owner_pin_recovery(o,s,d,old_pin,old_key)<>'provisioned'
 or public.nohut_provision_owner_pin_recovery(o,s,d,old_pin,new_key)<>'already_provisioned'
 then raise exception 'recovery provisioning failed'; end if;
 t:=public.nohut_begin_owner_pin_enrollment(o,nd,old_pin);
 if t is null then raise exception 'ticket missing'; end if;
 for i in 1..3 loop perform public.nohut_check_owner_pin_entry(o,old_pin); end loop;
 if public.nohut_check_owner_pin_entry(o,old_pin)<>'refused'
 then raise exception 'PIN budget not exhausted'; end if;
 if public.nohut_recover_owner_pin_entry(o,repeat('e',64),new_pin,new_key)<>'refused'
 then raise exception 'wrong key accepted'; end if;
 if public.nohut_recover_owner_pin_entry(o,old_key,new_pin,new_key)<>'recovered'
 then raise exception 'valid recovery refused'; end if;
 if public.nohut_finish_owner_pin_enrollment(t,o,nd,ns,'58291')<>'refused'
 or public.nohut_check_owner_pin_entry(o,old_pin)<>'refused'
 or public.nohut_check_owner_pin_entry(o,new_pin)<>'verified'
 or public.nohut_recover_owner_pin_entry(o,old_key,old_pin,repeat('e',64))<>'refused'
 then raise exception 'old credential or ticket accepted'; end if;
 if nohut_private.session_status(o,s,d,'yonetici')<>'session_revoked'
 or nohut_private.session_status(o,ws,wd,'windows')<>'ok'
 or nohut_private.session_status(staff,ss,sd,'personel')<>'ok'
 then raise exception 'incorrect session revocation scope'; end if;
 if (select pin_verifier from nohut_private.devices where device_id=d) is not null
 then raise exception 'old device PIN retained'; end if;
end $$;
rollback;
