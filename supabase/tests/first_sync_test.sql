-- PR-05B continuation: first-synchronization control plane. Synthetic only.
\set ON_ERROR_STOP on
begin;
create function pg_temp.employee_tx(epoch uuid,rev bigint,seq bigint,body jsonb)
returns jsonb language sql as $$
with h as (select replace(epoch::text,'-','') e,body::text b,encode(sha256(convert_to(body::text,'UTF8')),'hex') bh),
 t as (select *,encode(sha256(convert_to('nohut-tx:'||e||':'||rev,'UTF8')),'hex') th from h)
select jsonb_build_object('authority_epoch',e,'schema_version',1,'source_revision',rev,'first_seq',seq,'last_seq',seq,'event_count',1,
 'tx_id',substr(th,1,8)||'-'||substr(th,9,4)||'-5'||substr(th,14,3)||'-a'||substr(th,18,3)||'-'||substr(th,21,12),
 'body_sha256',encode(sha256(convert_to(bh,'UTF8')),'hex'),
 'events',jsonb_build_array(jsonb_build_object('event_ordinal',0,'seq',seq,'event_id',e||':'||rev||':employees:core',
 'entity_type','employees','entity_id','core','op','upsert','payload_json',b,'payload',body,'body_sha256',bh))) from t
$$;
create function pg_temp.h(j jsonb) returns text language sql as $$
  select encode(sha256(convert_to(nohut_private.canonical_command_json(j),'UTF8')),'hex') $$;

do $$
declare r uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); mgr uuid:=gen_random_uuid();
  wd uuid:=gen_random_uuid(); ws uuid:=gen_random_uuid(); info jsonb; token text; bsha text:=repeat('b',64);
  ap uuid; mid uuid; mf jsonb; ev jsonb; b1 uuid:=gen_random_uuid(); res jsonb; cat uuid:=gen_random_uuid(); v1 uuid:=gen_random_uuid();
  definition jsonb; catpayload jsonb; mid_abort uuid; mid_fail uuid; tmp text;
begin
  insert into nohut_private.restaurants(restaurant_id) values(r);
  insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(r,e);
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template,is_owner)
    values(u,r,'synthfirstsyncowner',1,'Yönetici',true);
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template)
    values(mgr,r,'synthmanager',2,'Yönetici');
  perform nohut_private.enroll_device(u,wd,ws,'windows','Synthetic Windows');
  info:=nohut_private.enroll_windows_agent(u,ws,wd,'aal2',1,wd,e);
  token:=info->>'token';

  definition:='{"label_tr":"Synthetic category","label_en":null,"label_ar":null,"description_tr":null,"description_en":null,"description_ar":null,"active":true,"sort_order":1}';
  catpayload:=jsonb_build_object('source_updated_at','2026-11-27T12:00:00Z','rows',jsonb_build_array(
    jsonb_build_object('table','categories','data',jsonb_build_object('category_id',cat,'local_key','synthetic-category','current_version_id',v1)),
    jsonb_build_object('table','category_versions','data',definition||jsonb_build_object('category_id',cat,'category_version_id',v1,
      'content_sha256',nohut_private.command_envelope_sha256(definition)))));
  ev:=jsonb_build_array(
    jsonb_build_object('entity_type','typed_catalog','entity_id','qrCategories','payload',catpayload),
    jsonb_build_object('entity_type','employees','entity_id','core','payload','[{"id":1,"name":"Synthetic","active":true,"role":"staff"}]'::jsonb));
  mf:='{"snapshot_revision":7,"snapshot_seq":12,"schema_version":1,"counts":{"employees":1,"typed_catalog":1}}';

  -- Approval rules -------------------------------------------------------
  begin perform nohut_private.approve_first_sync(u,ws,wd,'aal1',1,e,'start',null,bsha); raise exception 'approved without MFA';
    exception when insufficient_privilege then null; end;
  begin perform nohut_private.approve_first_sync(mgr,ws,wd,'aal2',1,e,'start',null,bsha); raise exception 'non-owner approved';
    exception when insufficient_privilege then null; end;
  begin perform nohut_private.approve_first_sync(u,ws,wd,'aal2',1,e,'start',null,null); raise exception 'approved without backup fingerprint';
    exception when invalid_parameter_value then null; end;
  begin perform nohut_private.approve_first_sync(u,ws,wd,'aal2',99,e,'start',null,bsha); raise exception 'stale permission version approved';
    exception when insufficient_privilege then null; end;
  begin perform nohut_private.approve_first_sync(u,gen_random_uuid(),wd,'aal2',1,e,'start',null,bsha); raise exception 'unknown session approved';
    exception when insufficient_privilege then null; end;

  -- Scenario C: safe abort leaves nothing ------------------------------------
  ap:=nohut_private.approve_first_sync(u,ws,wd,'aal2',1,e,'start',null,bsha);
  begin perform nohut_private.first_sync_begin(repeat('0',64),ap,mf,pg_temp.h(mf)); raise exception 'bad token accepted';
    exception when insufficient_privilege then null; end;
  begin perform nohut_private.first_sync_begin(token,ap,mf,repeat('c',64)); raise exception 'manifest fingerprint ignored';
    exception when invalid_parameter_value then null; end;
  res:=nohut_private.first_sync_begin(token,ap,mf,pg_temp.h(mf));
  mid_abort:=(res->>'migration_id')::uuid;
  if res->>'status'<>'backup_verified' then raise exception 'begin failed %',res; end if;
  begin perform nohut_private.first_sync_begin(token,ap,mf,pg_temp.h(mf)); raise exception 'approval reused';
    exception when insufficient_privilege then null; end;
  begin perform nohut_private.approve_first_sync(u,ws,wd,'aal2',1,e,'start',null,bsha); raise exception 'second open migration approved';
    exception when insufficient_privilege then null; end;
  res:=nohut_private.first_sync_stage(token,mid_abort,b1,'part1',ev,pg_temp.h(ev));
  if res->>'status'<>'staged' then raise exception 'stage failed %',res; end if;
  if nohut_private.first_sync_stage(token,mid_abort,b1,'part1',ev,pg_temp.h(ev))->>'status'<>'duplicate' then raise exception 'stage not idempotent'; end if;
  if nohut_private.first_sync_stage(token,mid_abort,b1,'part1',ev-0,pg_temp.h(ev-0))->>'status'<>'conflict' then raise exception 'changed batch accepted'; end if;
  if (select count(*) from nohut_private.employees where restaurant_id=r)<>0
     or (select count(*) from nohut_private.categories where restaurant_id=r)<>0 then raise exception 'staging touched live tables'; end if;
  begin perform nohut_private.ingest_sync_transaction(r,e,pg_temp.employee_tx(e,8,13,'[]')); raise exception 'ingest allowed before activation';
    exception when insufficient_privilege then null; end;
  res:=nohut_private.first_sync_abort(token,mid_abort);
  if res->>'status'<>'safely_aborted' or exists(select 1 from nohut_private.first_sync_staging where restaurant_id=r and migration_id=mid_abort) then
    raise exception 'abort left staging %',res; end if;

  -- Scenario A: manifest mismatch fails verification ---------------------------
  ap:=nohut_private.approve_first_sync(u,ws,wd,'aal2',1,e,'start',null,bsha);
  mf:='{"snapshot_revision":7,"snapshot_seq":12,"schema_version":1,"counts":{"employees":2,"typed_catalog":1}}';
  mid_fail:=(nohut_private.first_sync_begin(token,ap,mf,pg_temp.h(mf))->>'migration_id')::uuid;
  perform nohut_private.first_sync_stage(token,mid_fail,gen_random_uuid(),'part1',ev,pg_temp.h(ev));
  res:=nohut_private.first_sync_finish_upload(token,mid_fail);
  if res->>'status'<>'failed' or (res->'mismatch'->'employees'->>'manifest')<>'2' then raise exception 'mismatch not detected %',res; end if;
  begin perform nohut_private.first_sync_activate(token,mid_fail,gen_random_uuid(),10); raise exception 'failed migration activated';
    exception when insufficient_privilege then null; end;

  -- Scenario B: staging rules, verify, activate, resume incremental ingest ----
  ap:=nohut_private.approve_first_sync(u,ws,wd,'aal2',1,e,'start',null,bsha);
  mf:='{"snapshot_revision":7,"snapshot_seq":12,"schema_version":1,"counts":{"employees":1,"typed_catalog":1}}';
  mid:=(nohut_private.first_sync_begin(token,ap,mf,pg_temp.h(mf))->>'migration_id')::uuid;
  begin perform nohut_private.first_sync_stage(token,mid,gen_random_uuid(),'bad',
      '[{"entity_type":"secrets","entity_id":"core","payload":{}}]'::jsonb,pg_temp.h('[{"entity_type":"secrets","entity_id":"core","payload":{}}]'::jsonb));
    raise exception 'unsupported entity staged'; exception when invalid_parameter_value then null; end;
  perform nohut_private.first_sync_stage(token,mid,gen_random_uuid(),'part1',ev,pg_temp.h(ev));
  begin perform nohut_private.first_sync_stage(token,mid,gen_random_uuid(),'dup',ev-0,pg_temp.h(ev-0)); raise exception 'entity staged twice';
    exception when invalid_parameter_value then null; end;
  if (select count(*) from nohut_private.first_sync_staging where restaurant_id=r and migration_id=mid)<>2 then raise exception 'failed batch left rows'; end if;
  begin perform nohut_private.first_sync_activate(token,mid,gen_random_uuid(),10); raise exception 'activated before verification';
    exception when insufficient_privilege then null; end;
  if nohut_private.first_sync_finish_upload(token,mid)->>'status'<>'verified' then raise exception 'verification failed'; end if;
  begin perform nohut_private.first_sync_activate(token,mid,gen_random_uuid(),10); raise exception 'activated without owner approval';
    exception when insufficient_privilege then null; end;
  begin perform nohut_private.approve_first_sync(u,ws,wd,'aal1',1,e,'activate',mid,null); raise exception 'activation approval without MFA';
    exception when insufficient_privilege then null; end;
  ap:=nohut_private.approve_first_sync(u,ws,wd,'aal2',1,e,'activate',mid,null);
  res:=nohut_private.first_sync_activate(token,mid,ap,1);
  if res->>'status'<>'applying' or (res->>'remaining')::int<>1 then raise exception 'chunked apply %',res; end if;
  if (select count(*) from nohut_private.employees where restaurant_id=r)<>1
     or (select count(*) from nohut_private.categories where restaurant_id=r)<>0 then raise exception 'apply order wrong'; end if;
  begin perform nohut_private.ingest_sync_transaction(r,e,pg_temp.employee_tx(e,8,13,'[]')); raise exception 'ingest allowed mid-apply';
    exception when insufficient_privilege then null; end;
  res:=nohut_private.first_sync_activate(token,mid,ap,10); -- resume; consumed approval is not reused
  if res->>'status'<>'active' or res->>'acked_through_seq'<>'12' then raise exception 'activation %',res; end if;
  if (select count(*) from nohut_private.categories where restaurant_id=r)<>1 then raise exception 'catalog not applied'; end if;
  if nohut_private.first_sync_activate(token,mid,gen_random_uuid(),10)->>'status'<>'active' then raise exception 'activate not idempotent'; end if;
  -- Incremental sync resumes at seq 13 / revision 8.
  if nohut_private.ingest_sync_transaction(r,e,pg_temp.employee_tx(e,8,13,'[{"id":1,"name":"Renamed","active":true}]'))->>'status'<>'accepted' then
    raise exception 'incremental ingest did not resume'; end if;
  if nohut_private.ingest_sync_transaction(r,e,pg_temp.employee_tx(e,9,14,'[]'))->>'status' is null then raise exception 'ingest broken'; end if;
  if nohut_private.first_sync_status(token)->>'status'<>'active' or (nohut_private.first_sync_status(token)->>'unapplied')::int<>0 then raise exception 'status wrong'; end if;
  begin perform nohut_private.approve_first_sync(u,ws,wd,'aal2',1,e,'start',null,bsha); raise exception 'second first-sync approved after activation';
    exception when insufficient_privilege then null; end;
  if (select count(*) from nohut_private.security_audit where restaurant_id=r and action in ('first_sync_approved','first_sync_activated'))<4 then raise exception 'audit missing'; end if;

  -- Supported snapshot entity list stays aligned with ingest (drift pin).
  if nohut_private.snapshot_event_rank('employees','core') is distinct from 0
     or nohut_private.snapshot_event_rank('typed_order','12') is distinct from 30
     or nohut_private.snapshot_event_rank('typed_order','x') is not null
     or nohut_private.snapshot_event_rank('typed_catalog','unknown') is not null
     or nohut_private.snapshot_event_rank('typed_ledger','cashBook') is distinct from 70
     or nohut_private.snapshot_event_rank('orders','12') is not null then raise exception 'rank table drifted'; end if;

  -- Client roles: only the token-scoped public surface, never tables.
  set local role anon;
  if public.nohut_agent_first_sync_status(token)->>'status'<>'active' then raise exception 'public status failed'; end if;
  begin perform public.nohut_agent_first_sync_status(repeat('0',64)); raise exception 'public bad token';
    exception when insufficient_privilege then null; end;
  begin perform 1 from nohut_private.first_sync_staging; raise exception 'anon read staging'; exception when insufficient_privilege then null; end;
  begin perform nohut_private.first_sync_activate(token,mid,gen_random_uuid(),1); raise exception 'anon called private function';
    exception when insufficient_privilege then null; end;
  reset role;
  if has_function_privilege('authenticated','public.nohut_first_sync_approve(uuid,uuid,text,uuid,text)','EXECUTE') is not true
     or has_function_privilege('anon','public.nohut_first_sync_approve(uuid,uuid,text,uuid,text)','EXECUTE') then raise exception 'approve grants wrong'; end if;
end $$;
rollback;
select 'PASS: first sync (owner approval, staging, verify, abort, activate, resume incremental ingest)' as result;
