\set ON_ERROR_STOP on
-- Yemeksepeti / Migros Yemek day reports from the Windows CSV import. Synthetic data only.
begin;
do $$
declare r uuid:=gen_random_uuid(); other uuid:=gen_random_uuid(); bad jsonb; p2 jsonb;
  p jsonb:='{"source_updated_at":"2026-12-21T12:00:00Z","days":[
    {"platform":"yemeksepeti","day":"2026-12-20","gross_kurus":45000,"order_count":2,"reported_net_kurus":36000,
     "voided":false,"updated_at":"2026-12-21T11:00:00Z","orders":[
       {"id":"YS-1","opened_at":"2026-12-20T12:10:00+03:00","gross_kurus":30000,"net_kurus":24000,"status":"delivered"},
       {"id":"YS-2","opened_at":"2026-12-20T13:15:00+03:00","gross_kurus":15000,"net_kurus":12000,"status":"delivered"},
       {"id":"YS-3","opened_at":"2026-12-20T14:00:00+03:00","gross_kurus":9000,"net_kurus":null,"status":"cancelled"}]},
    {"platform":"migros","day":"2026-12-20","gross_kurus":20000,"order_count":null,"reported_net_kurus":null,
     "voided":false,"updated_at":"2026-12-21T11:00:00Z","orders":[]}]}';
begin
  insert into nohut_private.restaurants(restaurant_id) values(r),(other);
  perform nohut_private.apply_typed_platform(r,70,'reports:core',p);
  perform nohut_private.apply_typed_platform(r,71,'reports:core',p);  -- idempotent
  if (select count(*) from nohut_private.orders where restaurant_id=r and deleted_at is null) <> 3
    or (select count(*) from nohut_private.orders where restaurant_id=r and status='Delivered' and channel='yemeksepeti') <> 2
    or (select sum(total_kurus) from nohut_private.orders where restaurant_id=r and status='Delivered') <> 45000
    or (select count(*) from nohut_private.orders where restaurant_id=r and cancelled) <> 1
    or (select business_day from nohut_private.orders where restaurant_id=r and local_order_id='report:yemeksepeti:YS-1') <> '2026-12-20'
    or (select entity_version from nohut_private.orders where local_order_id='report:yemeksepeti:YS-1' and restaurant_id=r) <> 1 then
    raise exception 'report orders not projected exactly';
  end if;
  if (select count(*) from nohut_private.platform_day_reports where restaurant_id=r) <> 2
    or (select reported_net_kurus from nohut_private.platform_day_reports where restaurant_id=r and platform='yemeksepeti') <> 36000 then
    raise exception 'day declarations not stored';
  end if;
  -- Replace the day: YS-2 removed, YS-1 changed; the Migros day withdrawn (voided).
  p2 := jsonb_set(jsonb_set(jsonb_set(p, '{days,0,orders}',
    '[{"id":"YS-1","opened_at":"2026-12-20T12:10:00+03:00","gross_kurus":31000,"net_kurus":25000,"status":"delivered"}]'),
    '{days,0,gross_kurus}', '31000'), '{days,1,voided}', 'true');
  p2 := jsonb_set(p2, '{days,0,reported_net_kurus}', '25000');
  perform nohut_private.apply_typed_platform(r,72,'reports:core',p2);
  if (select count(*) from nohut_private.orders where restaurant_id=r and deleted_at is null) <> 1
    or (select total_kurus from nohut_private.orders where restaurant_id=r and local_order_id='report:yemeksepeti:YS-1') <> 31000
    or (select entity_version from nohut_private.orders where restaurant_id=r and local_order_id='report:yemeksepeti:YS-1') <> 2
    or not (select voided from nohut_private.platform_day_reports where restaurant_id=r and platform='migros') then
    raise exception 'replacement not applied';
  end if;
  -- Empty set: everything leaves the cloud; other restaurants untouched.
  perform nohut_private.apply_typed_platform(other,70,'reports:core',p);
  perform nohut_private.apply_typed_platform(r,73,'reports:core','{"source_updated_at":"2026-12-21T12:30:00Z","days":[]}');
  if exists(select 1 from nohut_private.orders where restaurant_id=r and deleted_at is null)
    or exists(select 1 from nohut_private.platform_day_reports where restaurant_id=r)
    or (select count(*) from nohut_private.orders where restaurant_id=other and deleted_at is null) <> 3 then
    raise exception 'full-set removal wrong';
  end if;
  -- Restored after removal.
  perform nohut_private.apply_typed_platform(r,74,'reports:core',p);
  if (select count(*) from nohut_private.orders where restaurant_id=r and deleted_at is null) <> 3 then
    raise exception 'restore after removal failed';
  end if;
  for bad in select unnest(array[
    jsonb_set(p,'{days,0,platform}','"trendyol"'),
    jsonb_set(p,'{days,0,orders,0,status}','"preparing"'),
    jsonb_set(p,'{days,0,orders,0,customer_phone}','"synthetic"'),
    jsonb_set(p,'{days,0,orders,0,opened_at}','"2026-12-21T12:10:00+03:00"'),
    jsonb_set(p,'{days,0,orders,0,opened_at}','"2026-12-20T09:10:00Z"'),
    jsonb_set(p,'{days,0,reported_net_kurus}','99999'),
    jsonb_set(p,'{days,0,gross_kurus}','-1'),
    jsonb_set(p,'{days,1}', p->'days'->0),
    jsonb_set(p,'{days,0,orders,1}', p->'days'->0->'orders'->0),
    jsonb_set(p,'{days}','{}')
  ]) loop
    begin perform nohut_private.apply_typed_platform(r,75,'reports:core',bad);
      raise exception 'invalid report accepted: %', bad;
    exception when invalid_parameter_value then null;
    end;
  end loop;
  if exists(select 1 from nohut_private.orders where restaurant_id=r and source_revision=75)
    or exists(select 1 from nohut_private.platform_day_reports where source_revision=75) then
    raise exception 'invalid report persisted';
  end if;
  if has_table_privilege('authenticated','nohut_private.platform_day_reports','select,insert,update,delete')
     or has_table_privilege('anon','nohut_private.platform_day_reports','select,insert,update,delete')
     or has_function_privilege('authenticated','nohut_private.apply_platform_reports(uuid,bigint,jsonb)','execute') then
    raise exception 'report access leaked';
  end if;
end $$;
rollback;
