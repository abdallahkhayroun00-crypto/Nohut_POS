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
rollback;
