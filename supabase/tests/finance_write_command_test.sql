\set ON_ERROR_STOP on
-- Generic Finans write over the cloud command queue (synthetic data only).
begin;
do $$
declare bad jsonb;
begin
  perform nohut_private.validate_command_payload('finance_write',
    '{"action":"other_create","data":{"date":"2026-12-01","category":"Diğer","name":"synthetic","amountCents":1500,"paymentMethod":"Nakit"}}'::jsonb);
  perform nohut_private.validate_command_payload('finance_write',
    '{"action":"payroll_rate","data":{"employeeId":1,"rateCents":100000}}'::jsonb);
  for bad in select * from jsonb_array_elements('[
    {"action":"payroll_payment","data":{}},
    {"action":"drop_everything","data":{}},
    {"action":"other_create"},
    {"action":"other_create","data":"x"},
    {"action":"other_create","data":{},"staffId":3},
    {"action":"other_create","data":{"password":"x"}}
  ]') loop
    begin
      perform nohut_private.validate_command_payload('finance_write', bad);
      raise exception 'invalid finance_write accepted: %', bad;
    exception when invalid_parameter_value or insufficient_privilege then null; end;
  end loop;
end $$;

do $$
declare r uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); s uuid:=gen_random_uuid();
  d uuid:=gen_random_uuid(); ss uuid:=gen_random_uuid(); sd uuid:=gen_random_uuid(); sss uuid:=gen_random_uuid();
  q uuid:=gen_random_uuid();
  exp jsonb:='{"action":"other_create","data":{"date":"2026-12-01","category":"Diğer","name":"synthetic","amountCents":1500,"paymentMethod":"Nakit"}}';
  rate jsonb:='{"action":"payroll_rate","data":{"employeeId":1,"rateCents":100000}}';
begin
  insert into nohut_private.restaurants(restaurant_id) values(r);
  insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(r,e);
  insert into nohut_private.sync_migrations(restaurant_id,migration_id,authority_epoch,snapshot_revision,snapshot_seq,schema_version,manifest_sha256,status)
    values(r,gen_random_uuid(),e,0,0,1,repeat('a',64),'active');
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template)
    values(u,r,'syntheticfinowner',1,'Yönetici'),(gen_random_uuid(),r,'syntheticfinstaff',2,'Personel');
  insert into nohut_private.user_grants(user_id,operation_id) values(u,'finance.edit');
  perform nohut_private.enroll_device(u,d,ss,'yonetici','Synthetic');

  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',ss,'aal','aal1')::text,true);
  set local role authenticated;
  -- finance.edit queues an expense once; a lost ACK retry is a duplicate.
  if public.nohut_enqueue_command(d,'yonetici',1,q,'finance_write',exp)->>'status'<>'accepted' then raise exception 'expense not queued'; end if;
  if public.nohut_enqueue_command(d,'yonetici',1,q,'finance_write',exp)->>'status'<>'duplicate' then raise exception 'retry not idempotent'; end if;
  -- payroll_* needs payroll.manage, which this user lacks.
  begin
    perform public.nohut_enqueue_command(d,'yonetici',1,gen_random_uuid(),'finance_write',rate);
    raise exception 'payroll sub-action queued without payroll.manage';
  exception when insufficient_privilege then null; end;
  -- Same request id with another payload is a conflict, never a second write.
  if public.nohut_enqueue_command(d,'yonetici',1,q,'finance_write',
      jsonb_set(exp,'{data,amountCents}','9999'))->>'status'<>'conflict' then raise exception 'reused id accepted'; end if;
  reset role;
end $$;
rollback;
