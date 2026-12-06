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
 rs uuid:=gen_random_uuid();
 old_pin text:=repeat('a',64); new_pin text:=repeat('b',64);
 et uuid; t uuid; t2 uuid; stamp bigint; amr jsonb;
begin
 if has_function_privilege('authenticated','public.nohut_begin_owner_totp_recovery(uuid)','EXECUTE')
 or has_function_privilege('anon','public.nohut_finish_owner_totp_recovery(uuid,text)','EXECUTE')
 or has_function_privilege('service_role','public.nohut_finish_owner_totp_recovery(uuid,text)','EXECUTE')
 or has_table_privilege('authenticated','nohut_private.owner_totp_recovery_tickets','SELECT')
 then raise exception 'unsafe grants'; end if;
 perform nohut_private.enroll_device(o,d,s,'yonetici','Synthetic');
 perform nohut_private.set_pin(o,d,s,'58291');
 perform nohut_private.enroll_device(o,wd,ws,'windows','Synthetic Windows');
 perform nohut_private.enroll_device(staff,sd,ss,'personel','Synthetic staff');
 if public.nohut_provision_owner_pin_entry(o,s,d,'58291',old_pin)<>'provisioned'
 then raise exception 'bootstrap failed'; end if;
 et:=public.nohut_begin_owner_pin_enrollment(o,nd,old_pin);
 if et is null then raise exception 'enrollment ticket missing'; end if;
 for i in 1..4 loop perform public.nohut_check_owner_pin_entry(o,old_pin); end loop;
 if public.nohut_check_owner_pin_entry(o,old_pin)<>'refused'
 then raise exception 'PIN budget not exhausted'; end if;
 if public.nohut_begin_owner_totp_recovery(staff) is not null then raise exception 'staff recovery accepted'; end if;
 t:=public.nohut_begin_owner_totp_recovery(o); t2:=public.nohut_begin_owner_totp_recovery(o);
 if t is null or t2 is null then raise exception 'independent recovery budget failed'; end if;
 stamp:=floor(extract(epoch from clock_timestamp()));
 amr:=jsonb_build_array(jsonb_build_object('method','totp','timestamp',stamp));
 perform set_config('request.jwt.claims',jsonb_build_object('sub',o,'session_id',rs,'aal','aal1','amr',amr)::text,true);
 if public.nohut_finish_owner_totp_recovery(t,new_pin)<>'refused' then raise exception 'AAL1 accepted'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',staff,'session_id',rs,'aal','aal2','amr',amr)::text,true);
 if public.nohut_finish_owner_totp_recovery(t,new_pin)<>'refused' then raise exception 'wrong user accepted'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',o,'session_id',rs,'aal','aal2','amr',jsonb_build_array(jsonb_build_object('method','totp','timestamp',stamp-600)))::text,true);
 if public.nohut_finish_owner_totp_recovery(t,new_pin)<>'refused' then raise exception 'stale TOTP accepted'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',o,'session_id',rs,'aal','aal2','amr',amr)::text,true);
 if public.nohut_finish_owner_totp_recovery(t,new_pin)<>'recovered' then raise exception 'valid recovery refused'; end if;
 if public.nohut_finish_owner_totp_recovery(t,old_pin)<>'refused'
 or public.nohut_finish_owner_totp_recovery(t2,old_pin)<>'refused'
 or public.nohut_finish_owner_pin_enrollment(et,o,nd,ns,'58291')<>'refused'
 or public.nohut_check_owner_pin_entry(o,old_pin)<>'refused'
 or public.nohut_check_owner_pin_entry(o,new_pin)<>'verified'
 then raise exception 'old credentials or ticket survived'; end if;
 if nohut_private.session_status(o,s,d,'yonetici')<>'session_revoked'
 or nohut_private.session_status(o,ws,wd,'windows')<>'ok'
 or nohut_private.session_status(staff,ss,sd,'personel')<>'ok'
 then raise exception 'wrong session revocation scope'; end if;
 for i in 1..3 loop
   if public.nohut_begin_owner_totp_recovery(o) is null then raise exception 'early limit'; end if;
 end loop;
 if public.nohut_begin_owner_totp_recovery(o) is not null then raise exception 'recovery limit bypass'; end if;
end $$;
rollback;
