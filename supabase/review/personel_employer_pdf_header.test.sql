-- Disposable CI only, using the existing synthetic auth schema.
-- The separate workflow supplies a Vault relation stub; no production data.
begin;
do $test$
declare
  r1 uuid := gen_random_uuid(); r2 uuid := gen_random_uuid();
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid();
  other_user uuid := gen_random_uuid(); mgr uuid := gen_random_uuid();
  unlinked uuid := gen_random_uuid();
  da uuid := gen_random_uuid(); db uuid := gen_random_uuid();
  doo uuid := gen_random_uuid(); dm uuid := gen_random_uuid(); du uuid := gen_random_uuid();
  sa uuid := gen_random_uuid(); sb uuid := gen_random_uuid();
  so uuid := gen_random_uuid(); sm uuid := gen_random_uuid(); su uuid := gen_random_uuid();
  expected jsonb := '{"status":"ok","business":"Synthetic","employer":"Test Person","address":"Example Address","tax_office":"Example","tax_number":"00000000000"}';
  res jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1),(r2);
  insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner,active,pos_employee_id,permission_version) values
    (a,r1,'syn_header_a','Personel',false,true,1,1),
    (b,r1,'syn_header_b','Personel',false,true,2,1),
    (other_user,r2,'syn_header_other','Personel',false,true,1,1),
    (mgr,r1,'syn_header_mgr','Yönetici',true,true,3,1),
    (unlinked,r1,'syn_header_unlinked','Personel',false,true,null,1);
  insert into nohut_private.user_grants(user_id,operation_id) values
    (a,'payroll.self.view'),(b,'payroll.self.view'),(other_user,'payroll.self.view'),(unlinked,'payroll.self.view');
  perform nohut_private.enroll_device(a,da,sa,'personel','Test A');
  perform nohut_private.enroll_device(b,db,sb,'personel','Test B');
  perform nohut_private.enroll_device(other_user,doo,so,'personel','Test Other');
  perform nohut_private.enroll_device(mgr,dm,sm,'yonetici','Test Manager');
  perform nohut_private.enroll_device(unlinked,du,su,'personel','Test Unlinked');
  insert into vault.decrypted_secrets(name,decrypted_secret)
    values('nohut_personel_employer_pdf_header_v1',((expected-'status')||jsonb_build_object('restaurant_id',r1,'extra','must not leak'))::text);

  if has_function_privilege('anon','public.nohut_personel_employer_pdf_header(uuid,text,bigint)','execute')
    or has_function_privilege('authenticated','nohut_private.personel_employer_pdf_header(uuid,text,bigint)','execute')
    or has_table_privilege('authenticated','vault.decrypted_secrets','select')
    or has_table_privilege('anon','vault.decrypted_secrets','select') then
    raise exception 'unexpected grant';
  end if;

  perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'session_id',sa,'role','authenticated')::text,true);
  execute 'set local role authenticated';
  res := public.nohut_personel_employer_pdf_header(da,'personel',1);
  if res is distinct from expected then raise exception 'first employee output or field allowlist mismatch'; end if;
  begin
    perform public.nohut_personel_employer_pdf_header(da,'personel',99);
    raise exception 'stale permission accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.nohut_personel_employer_pdf_header(db,'personel',1);
    raise exception 'foreign device accepted';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';

  perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'session_id',sb,'role','authenticated')::text,true);
  execute 'set local role authenticated';
  res := public.nohut_personel_employer_pdf_header(db,'personel',1);
  if res is distinct from expected then raise exception 'second employee not served'; end if;
  execute 'reset role';

  perform set_config('request.jwt.claims',jsonb_build_object('sub',other_user,'session_id',so,'role','authenticated')::text,true);
  execute 'set local role authenticated';
  res := public.nohut_personel_employer_pdf_header(doo,'personel',1);
  if res is distinct from '{"status":"unavailable"}'::jsonb then raise exception 'cross-tenant leak'; end if;
  execute 'reset role';

  perform set_config('request.jwt.claims',jsonb_build_object('sub',mgr,'session_id',sm,'role','authenticated')::text,true);
  execute 'set local role authenticated';
  begin
    perform public.nohut_personel_employer_pdf_header(dm,'yonetici',1);
    raise exception 'manager client allowed';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';

  perform set_config('request.jwt.claims',jsonb_build_object('sub',unlinked,'session_id',su,'role','authenticated')::text,true);
  execute 'set local role authenticated';
  begin
    perform public.nohut_personel_employer_pdf_header(du,'personel',1);
    raise exception 'unlinked user allowed';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';

  perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'session_id',sa,'role','authenticated')::text,true);
  update vault.decrypted_secrets set decrypted_secret = jsonb_build_object('restaurant_id',r1,'tax_number','bad')::text;
  execute 'set local role authenticated';
  res := public.nohut_personel_employer_pdf_header(da,'personel',1);
  if res is distinct from '{"status":"unavailable"}'::jsonb then raise exception 'malformed header'; end if;
  execute 'reset role';
  delete from vault.decrypted_secrets;
  execute 'set local role authenticated';
  res := public.nohut_personel_employer_pdf_header(da,'personel',1);
  if res is distinct from '{"status":"unavailable"}'::jsonb then raise exception 'missing header'; end if;
  execute 'reset role';
  update nohut_private.devices set revoked_at = now() where device_id = da;
  execute 'set local role authenticated';
  begin
    perform public.nohut_personel_employer_pdf_header(da,'personel',1);
    raise exception 'revoked device accepted';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';
  perform set_config('request.jwt.claims','{}',true);
  execute 'set local role authenticated';
  begin
    perform public.nohut_personel_employer_pdf_header(da,'personel',1);
    raise exception 'anonymous claims allowed';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';
end $test$;
rollback;
