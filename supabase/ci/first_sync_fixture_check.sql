-- Cross-language check: a REAL Windows first-sync snapshot (written by
-- flutter_desktop/test/first_sync_fixture_test.dart) goes through the real
-- SQL contract: manifest/batch hashes computed in Dart must equal the ones
-- recomputed by canonical_command_json, and the typed appliers must accept
-- the real payloads. Usage:
--   psql -v fixture="$(cat fixture.json)" -f supabase/ci/first_sync_fixture_check.sql
\set ON_ERROR_STOP on
begin;
select set_config('nohut.fx', :'fixture', false);
do $$
declare fx jsonb:=current_setting('nohut.fx')::jsonb; r uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); u uuid:=gen_random_uuid();
  wd uuid:=gen_random_uuid(); ws uuid:=gen_random_uuid(); token text; ap uuid; mid uuid; b jsonb; res jsonb;
  n integer; orders integer; pays integer;
begin
  insert into nohut_private.restaurants(restaurant_id) values(r);
  insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(r,e);
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template,is_owner) values(u,r,'fixtureowner',1,'Yönetici',true);
  perform nohut_private.enroll_device(u,wd,ws,'windows','Synthetic Windows');
  token:=(nohut_private.enroll_windows_agent(u,ws,wd,'aal2',1,wd,e))->>'token';
  ap:=nohut_private.approve_first_sync(u,ws,wd,'aal2',1,e,'start',null,repeat('b',64));
  mid:=((nohut_private.first_sync_begin(token,ap,fx->'manifest',fx->>'manifest_sha256'))->>'migration_id')::uuid;
  for b in select value from jsonb_array_elements(fx->'batches') loop
    res:=nohut_private.first_sync_stage(token,mid,(b->>'batch_id')::uuid,b->>'category',b->'events',b->>'sha256');
    if res->>'status'<>'staged' then raise exception 'stage refused: %',res; end if;
  end loop;
  res:=nohut_private.first_sync_finish_upload(token,mid);
  if res->>'status'<>'verified' then raise exception 'verification failed: %',res; end if;
  ap:=nohut_private.approve_first_sync(u,ws,wd,'aal2',1,e,'activate',mid,null);
  loop
    res:=nohut_private.first_sync_activate(token,mid,ap,5);
    exit when res->>'status'='active';
    if res->>'status'<>'applying' then raise exception 'activation refused: %',res; end if;
  end loop;
  select count(*) into orders from nohut_private.orders where restaurant_id=r;
  select count(*) into pays from nohut_private.payments where restaurant_id=r;
  if orders<>3 or pays<>2 then raise exception 'applied rows wrong: orders %, payments %',orders,pays; end if;
  if (select count(*) from nohut_private.employees where restaurant_id=r)<>2 then raise exception 'employees missing'; end if;
  if not exists(select 1 from nohut_private.employees where restaurant_id=r and display_name='Sentetik Çalışan Şükrü') then raise exception 'Turkish text altered'; end if;
  if (select last_acked_seq from nohut_private.sync_checkpoints where restaurant_id=r)<>(fx->'manifest'->>'snapshot_seq')::bigint
     or (select last_acked_revision from nohut_private.sync_checkpoints where restaurant_id=r)<>(fx->'manifest'->>'snapshot_revision')::bigint then
    raise exception 'checkpoint not at snapshot'; end if;
end $$;
rollback;
select 'PASS: real Windows snapshot accepted by the real first-sync contract' as result;
