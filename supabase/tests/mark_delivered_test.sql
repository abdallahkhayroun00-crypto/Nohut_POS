-- "Teslim Edildi" exactly as the phones send it.
begin;
do $$
declare
  p jsonb := '{"action":"status","status":"Teslim Edildi","orderId":5,"expectedRevision":10,"expectedOrder":{"totalCents":1000,"paidCents":0,"dueCents":1000,"table":3}}';
  bad jsonb;
  caught boolean;
begin
  perform nohut_private.validate_command_payload('mark_delivered', p);
  perform nohut_private.validate_command_payload('mark_delivered', p - 'expectedOrder');
  perform nohut_private.validate_command_payload('mark_delivered', p - 'status');
  foreach bad in array array[p || '{"status":"Hazır"}', p || '{"status":null}', p || '{"action":"close"}', p || '{"table":4}'] loop
    caught := false;
    begin
      perform nohut_private.validate_command_payload('mark_delivered', bad);
    exception when invalid_parameter_value then caught := true; end;
    if not caught then raise exception 'must be refused: %', bad; end if;
  end loop;
end $$;
rollback;
