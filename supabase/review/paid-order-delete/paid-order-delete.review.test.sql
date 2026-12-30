begin;
do $test$
declare p jsonb := '{"expectedRevision":123,"orderId":1200,"action":"delete","confirmed":true,"reason":"Test","expectedAuthorityEpoch":"12345678-1234-1234-1234-123456789abc"}';
begin
  perform nohut_private.validate_command_payload('delete_order', p);
  perform nohut_private.validate_command_payload('delete_order', p-'expectedAuthorityEpoch');
  begin
    perform nohut_private.validate_command_payload('delete_order', p || '{"expectedRevision":0}');
    raise exception 'zero revision accepted';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform nohut_private.validate_command_payload('delete_order', p || '{"expectedAuthorityEpoch":"bad"}');
    raise exception 'bad epoch accepted';
  exception when sqlstate '22023' then null;
  end;
end $test$;
-- A paid archive retains its payment as evidence; the day summary must not change.
do $test$
declare
  rid uuid := '8c111111-1111-4111-8111-111111111111';
  oid uuid := '8c222222-2222-4222-8222-222222222222';
  pid uuid := '8c333333-3333-4333-8333-333333333333';
  d date := '2026-12-30';
  baseline text;
begin
  insert into nohut_private.restaurants(restaurant_id) values(rid);
  baseline := nohut_private.day_summary(rid,d);
  insert into nohut_private.orders(restaurant_id,order_id,local_order_id,channel,opened_at,closed_at,business_day,status,total_kurus,entity_version,source_revision,updated_at,paid_kurus,due_kurus,deleted_at)
  values(rid,oid,'1200','gel_al','2026-12-30 20:09+03','2026-12-30 20:10+03',d,'closed',59500,1,1,now(),59500,0,now());
  insert into nohut_private.payments(restaurant_id,order_id,payment_id,method,amount_kurus,recorded_at,entity_version,source_revision,updated_at,net_kurus)
  values(rid,oid,pid,'kart',59500,'2026-12-30 20:10+03',1,1,now(),59500);
  if nohut_private.day_summary(rid,d) is distinct from baseline then
    raise exception 'archived paid order leaked into day summary';
  end if;
end $test$;
rollback;
