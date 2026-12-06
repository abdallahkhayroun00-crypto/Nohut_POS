\set ON_ERROR_STOP on
begin;
do $$
declare r uuid:=gen_random_uuid(); other uuid:=gen_random_uuid(); bad jsonb;
  p jsonb:='{"source_updated_at":"2026-12-06T12:25:00Z","audit_entries":[{"package_id":"synthetic-package","order_number":"42","action":"accept","result":"DOĞRULANDI","occurred_at":"2026-12-02T15:14:00Z"},{"package_id":"synthetic-package","order_number":"42","action":"accept","result":"DOĞRULANDI","occurred_at":"2026-12-02T15:14:00Z"}]}';
begin
  insert into nohut_private.restaurants(restaurant_id) values(r),(other);
  perform nohut_private.apply_typed_platform(r,64,'audit:tgo',p);
  perform nohut_private.apply_typed_platform(r,64,'audit:tgo',p);
  perform nohut_private.apply_typed_platform(other,64,'audit:tgo',p);
  if (select count(*) from nohut_private.tgo_operation_audit_snapshots where restaurant_id=r)<>1
    or (select audit_entries from nohut_private.tgo_operation_audit_snapshots where restaurant_id=r) is distinct from p->'audit_entries' then
    raise exception 'history not retained exactly';
  end if;
  for bad in select unnest(array[
    jsonb_set(p,'{audit_entries,0,action}','"unknown"'),
    jsonb_set(p,'{audit_entries,0,result}','"unknown"'),
    jsonb_set(p,'{audit_entries,0,customer_phone}','"synthetic"'),
    jsonb_set(p,'{audit_entries,0,occurred_at}','"2026-12-02"'),
    jsonb_set(p,'{audit_entries,0,package_id}','"untrusted:identity"'),
    jsonb_set(p,'{audit_entries}','{}')
  ]) loop
    begin perform nohut_private.apply_typed_platform(r,65,'audit:tgo',bad);
      raise exception 'invalid audit accepted';
    exception when invalid_parameter_value then null;
    end;
  end loop;
  if exists(select 1 from nohut_private.tgo_operation_audit_snapshots where source_revision=65) then
    raise exception 'invalid history persisted';
  end if;
  if has_table_privilege('authenticated','nohut_private.tgo_operation_audit_snapshots','select,insert,update,delete')
     or has_table_privilege('anon','nohut_private.tgo_operation_audit_snapshots','select,insert,update,delete')
     or has_table_privilege('service_role','nohut_private.tgo_operation_audit_snapshots','select,insert,update,delete')
     or has_function_privilege('authenticated','nohut_private.apply_tgo_operation_audit(uuid,bigint,jsonb)','execute') then
    raise exception 'audit access leaked';
  end if;
end $$;
-- End-to-end scoped Windows RPC with the incident's checkpoint shape.
create function pg_temp.audit_tx(epoch uuid,rev bigint,seq bigint,p jsonb)
returns jsonb language sql as $$
  with h as (select replace(epoch::text,'-','') as e,
    encode(sha256(convert_to('nohut-tx:'||replace(epoch::text,'-','')||':'||rev,'UTF8')),'hex') as th,
    encode(sha256(convert_to(p::text,'UTF8')),'hex') as ph)
  select jsonb_build_object('authority_epoch',e,'schema_version',1,
    'source_revision',rev,'first_seq',seq,'last_seq',seq,'event_count',1,
    'tx_id',substr(th,1,8)||'-'||substr(th,9,4)||'-5'||substr(th,14,3)||'-a'||substr(th,18,3)||'-'||substr(th,21,12),
    'body_sha256',encode(sha256(convert_to(ph,'UTF8')),'hex'),
    'events',jsonb_build_array(jsonb_build_object('event_ordinal',0,'seq',seq,
      'event_id',e||':'||rev||':typed_platform:audit:tgo','entity_type','typed_platform',
      'entity_id','audit:tgo','op','upsert','payload_json',p::text,'payload',p,'body_sha256',ph))) from h
$$;
do $$
declare r uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); u uuid:=gen_random_uuid();
  d uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); token text; tx jsonb; bad jsonb;
  p jsonb:='{"source_updated_at":"2026-12-06T12:25:00Z","audit_entries":[{"package_id":"synthetic","order_number":"42","action":"ready","result":"DOĞRULANDI","occurred_at":"2026-12-02T15:14:00Z"}]}';
begin
  insert into nohut_private.restaurants(restaurant_id) values(r);
  insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(r,e);
  insert into nohut_private.sync_checkpoints(restaurant_id,authority_epoch,last_acked_seq,last_acked_revision) values(r,e,63,63);
  insert into nohut_private.sync_migrations(restaurant_id,migration_id,authority_epoch,snapshot_revision,snapshot_seq,schema_version,manifest_sha256,status)
    values(r,gen_random_uuid(),e,63,63,1,repeat('a',64),'active');
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template,is_owner)
    values(u,r,'synthetictgoauditowner',1,'Yönetici',true);
  perform nohut_private.enroll_device(u,d,s,'windows','Synthetic Windows');
  token:=nohut_private.enroll_windows_agent(u,s,d,'aal2',1,d,e)->>'token';
  tx:=pg_temp.audit_tx(e,64,64,p);
  bad:=pg_temp.audit_tx(e,64,64,jsonb_set(p,'{audit_entries,0,result}','"invalid"'));
  set local role anon;
  begin perform public.nohut_agent_ingest(token,bad);raise exception 'invalid audit RPC accepted';
    exception when invalid_parameter_value then null; end;
  if (public.nohut_agent_checkpoint(token)->>'last_acked_seq')::bigint<>63 then
    raise exception 'invalid audit advanced ACK';
  end if;
  if public.nohut_agent_ingest(token,tx) is distinct from '{"status":"accepted","acked_through_seq":64}'::jsonb then
    raise exception 'audit RPC did not ACK original sequence';
  end if;
  if public.nohut_agent_ingest(token,tx) is distinct from '{"status":"duplicate","acked_through_seq":64}'::jsonb then
    raise exception 'audit retry not idempotent';
  end if;
  reset role;
  if (select count(*) from nohut_private.tgo_operation_audit_snapshots where restaurant_id=r)<>1
    or (select count(*) from nohut_private.sync_event_ids where restaurant_id=r and seq=64)<>1 then
    raise exception 'audit/checkpoint not atomic';
  end if;
end $$;
rollback;
