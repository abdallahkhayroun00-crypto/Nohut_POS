-- Immutable, bounded operator outcome snapshots. No raw platform payloads or
-- customer contact fields. The authenticated Windows ingest RPC owns tenancy.
begin;
create table nohut_private.tgo_operation_audit_snapshots (
  restaurant_id uuid not null references nohut_private.restaurants(restaurant_id),
  source_revision bigint not null check (source_revision >= 0),
  content_sha256 text not null check (content_sha256 ~ '^[0-9a-f]{64}$'),
  source_updated_at timestamptz not null,
  audit_entries jsonb not null check (
    jsonb_typeof(audit_entries) = 'array' and jsonb_array_length(audit_entries) <= 200),
  primary key (restaurant_id, source_revision, content_sha256)
);
alter table nohut_private.tgo_operation_audit_snapshots enable row level security;
alter table nohut_private.tgo_operation_audit_snapshots force row level security;
do $$ begin
  execute format('create policy tgo_audit_owner on nohut_private.tgo_operation_audit_snapshots for all to %I using (true) with check (true)',current_user);
end $$;
revoke all on nohut_private.tgo_operation_audit_snapshots from public,anon,authenticated,service_role;

create function nohut_private.apply_tgo_operation_audit(p_restaurant uuid,p_revision bigint,p jsonb)
returns void language plpgsql security invoker set search_path='' as $$
declare r jsonb; stamp timestamptz; digest text;
begin
  perform nohut_private.command_shape(p,'{"source_updated_at":"string","audit_entries":"array"}');
  stamp:=nohut_private.shift_timestamp(p->'source_updated_at');
  if jsonb_array_length(p->'audit_entries')>200 or p_revision<0 then
    raise exception 'invalid platform audit history' using errcode='22023';
  end if;
  for r in select value from jsonb_array_elements(p->'audit_entries') loop
    perform nohut_private.command_shape(r,'{"package_id":"string","order_number":"string","action":"string","result":"string","occurred_at":"string"}');
    if r->>'package_id' !~ '^[A-Za-z0-9_-]{0,100}$' or r->>'order_number' !~ '^[A-Za-z0-9_-]{0,100}$'
      or (r->>'package_id'='' and r->>'order_number'='')
      or r->>'action' not in ('accept','ready','cancel')
      or r->>'result' not in ('HATA','DOĞRULANDI','DOĞRULAMA BEKLENİYOR') then
      raise exception 'invalid platform audit outcome' using errcode='22023';
    end if;
    perform nohut_private.shift_timestamp(r->'occurred_at');
  end loop;
  digest:=nohut_private.command_envelope_sha256(jsonb_build_object('audit_entries',p->'audit_entries'));
  insert into nohut_private.tgo_operation_audit_snapshots
    (restaurant_id,source_revision,content_sha256,source_updated_at,audit_entries)
    values(p_restaurant,p_revision,digest,stamp,p->'audit_entries')
    on conflict (restaurant_id,source_revision,content_sha256) do nothing;
  if not exists(select 1 from nohut_private.tgo_operation_audit_snapshots
    where restaurant_id=p_restaurant and source_revision=p_revision
      and content_sha256=digest and audit_entries=p->'audit_entries') then
    raise exception 'platform audit identity conflict' using errcode='22023';
  end if;
end $$;
revoke all on function nohut_private.apply_tgo_operation_audit(uuid,bigint,jsonb) from public,anon,authenticated,service_role;

-- The reserved two-part identity cannot collide with a normal three-part
-- platform package identity. Reuse both existing ingest and snapshot routing.
do $$
declare definition text; anchor text:='begin
  perform nohut_private.command_shape(p,''{"source_updated_at":"string","source_key":"string","order_id":"string","record_id":"string","platform_version_id":"string","line_count":"integer","rows":"array"}'');';
begin
  select pg_get_functiondef('nohut_private.apply_typed_platform(uuid,bigint,text,jsonb)'::regprocedure) into definition;
  if length(definition)-length(replace(definition,anchor,''))<>length(anchor) then
    raise exception 'platform ingest definition drift';
  end if;
  execute replace(definition,anchor,'begin
  if p_source=''audit:tgo'' then
    perform nohut_private.apply_tgo_operation_audit(p_restaurant,p_revision,p);
    return;
  end if;
  '||substring(anchor from 9));
end $$;
commit;
