\set ON_ERROR_STOP on
-- Owner payroll payments over the cloud command queue (synthetic data only).
begin;
do $$
declare ok jsonb; bad jsonb;
begin
  perform nohut_private.validate_command_payload('payroll_payment',
    '{"employeeId":1,"weekStart":"2026-11-23","paidOn":"2026-11-30","method":"Nakit","cashCents":50000,"bankCents":0}'::jsonb);
  perform nohut_private.validate_command_payload('payroll_payment',
    '{"employeeId":1,"weekStart":"2026-11-23","paidOn":"2026-11-30","method":"Karma","kind":"Avans","cashCents":100,"bankCents":200,"note":"synthetic","expectedPaidCents":null}'::jsonb);
  for bad in select * from jsonb_array_elements('[
    {"employeeId":1,"weekStart":"2026-11-23","paidOn":"2026-11-30","method":"Kripto","cashCents":1,"bankCents":0},
    {"employeeId":1,"weekStart":"2026-11-23","paidOn":"2026-11-30","method":"Nakit","cashCents":0,"bankCents":0},
    {"employeeId":1,"weekStart":"2026-11-23","paidOn":"2026-11-30","method":"Nakit","cashCents":-5,"bankCents":10},
    {"employeeId":0,"weekStart":"2026-11-23","paidOn":"2026-11-30","method":"Nakit","cashCents":1,"bankCents":0},
    {"employeeId":1,"weekStart":"yesterday","paidOn":"2026-11-30","method":"Nakit","cashCents":1,"bankCents":0},
    {"employeeId":1,"weekStart":"2026-11-23","paidOn":"2026-11-30","method":"Nakit","cashCents":1,"bankCents":0,"staffId":9},
    {"employeeId":1,"weekStart":"2026-11-23","paidOn":"2026-11-30","method":"Nakit","cashCents":1,"bankCents":0,"kind":"Hediye"}
  ]') loop
    begin
      perform nohut_private.validate_command_payload('payroll_payment', bad);
      raise exception 'invalid payroll payment accepted: %', bad;
    exception when invalid_parameter_value then null; end;
  end loop;
end $$;

do $$
declare r uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); owner_u uuid:=gen_random_uuid(); staff_u uuid:=gen_random_uuid();
  od uuid:=gen_random_uuid(); os uuid:=gen_random_uuid(); sd uuid:=gen_random_uuid(); ss uuid:=gen_random_uuid();
  q uuid:=gen_random_uuid();
  payload jsonb:='{"employeeId":1,"weekStart":"2026-11-23","paidOn":"2026-11-30","method":"Nakit","cashCents":50000,"bankCents":0}';
begin
  insert into nohut_private.restaurants(restaurant_id) values(r);
  insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(r,e);
  insert into nohut_private.sync_migrations(restaurant_id,migration_id,authority_epoch,snapshot_revision,snapshot_seq,schema_version,manifest_sha256,status)
    values(r,gen_random_uuid(),e,0,0,1,repeat('a',64),'active');
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template)
    values(owner_u,r,'syntheticpayrollowner',1,'Yönetici'),(staff_u,r,'syntheticpayrollstaff',2,'Personel');
  insert into nohut_private.user_grants(user_id,operation_id) values(owner_u,'payroll.manage');
  perform nohut_private.enroll_device(owner_u,od,os,'yonetici','Synthetic');
  perform nohut_private.enroll_device(staff_u,sd,ss,'personel','Synthetic');

  -- An owner/Yönetici session with the grant queues the payment once.
  perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_u,'session_id',os,'aal','aal1')::text,true);
  set local role authenticated;
  if public.nohut_enqueue_command(od,'yonetici',1,q,'payroll_payment',payload)->>'status'<>'accepted' then raise exception 'payroll payment not queued'; end if;
  if public.nohut_enqueue_command(od,'yonetici',1,q,'payroll_payment',payload)->>'status'<>'duplicate' then raise exception 'lost ACK not idempotent'; end if;
  reset role;

  -- Personel can never queue it, even with the grant row.
  insert into nohut_private.user_grants(user_id,operation_id) values(staff_u,'payroll.manage');
  perform set_config('request.jwt.claims',jsonb_build_object('sub',staff_u,'session_id',ss,'aal','aal1')::text,true);
  set local role authenticated;
  begin
    perform public.nohut_enqueue_command(sd,'personel',1,gen_random_uuid(),'payroll_payment',payload);
    raise exception 'personel queued a payroll payment';
  exception when insufficient_privilege then null;
  end;
  reset role;
end $$;
rollback;
