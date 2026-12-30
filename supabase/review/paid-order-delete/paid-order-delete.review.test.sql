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
rollback;
