-- Synthetic: the command validator accepts the cloud order precondition,
-- Fiş Yazdır (printOrder) and İndirim (discount), and still refuses bad shapes.
do $t$
declare
  ok boolean;
begin
  perform nohut_private.validate_command_payload('record_payment', jsonb_build_object(
    'expectedRevision', 0, 'orderId', 7, 'action', 'pay', 'amountCents', 1500, 'confirmed', true,
    'method', 'Nakit', 'printReceipt', false,
    'expectedOrder', jsonb_build_object('totalCents', 1500, 'paidCents', 0, 'dueCents', 1500, 'table', 2)));
  perform nohut_private.validate_command_payload('move_order', jsonb_build_object(
    'expectedRevision', 0, 'orderId', 7, 'action', 'move', 'table', 3,
    'expectedOrder', jsonb_build_object('totalCents', 1500, 'paidCents', 0, 'dueCents', 1500)));
  perform nohut_private.validate_command_payload('print_payment_receipt', jsonb_build_object(
    'expectedRevision', 0, 'orderId', 7, 'action', 'printOrder'));
  perform nohut_private.validate_command_payload('print_payment_receipt', jsonb_build_object(
    'expectedRevision', 0, 'orderId', 7, 'action', 'printProductPayment', 'paymentId', 'p1'));
  perform nohut_private.validate_command_payload('record_payment', jsonb_build_object(
    'expectedRevision', 0, 'orderId', 7, 'action', 'discount', 'percent', 10, 'reason', 'Öğrenci'));

  -- Still refused.
  begin
    perform nohut_private.validate_command_payload('print_payment_receipt', jsonb_build_object(
      'expectedRevision', 0, 'orderId', 7, 'action', 'printProductPayment'));
    raise exception 'printProductPayment without paymentId accepted';
  exception when sqlstate '22023' then null; end;
  begin
    perform nohut_private.validate_command_payload('record_payment', jsonb_build_object(
      'expectedRevision', 0, 'orderId', 7, 'action', 'discount', 'percent', 150));
    raise exception 'discount 150 accepted';
  exception when sqlstate '22023' then null; end;
  begin
    perform nohut_private.validate_command_payload('record_payment', jsonb_build_object(
      'expectedRevision', 0, 'orderId', 7, 'action', 'pay', 'amountCents', 1500, 'confirmed', true,
      'method', 'Nakit', 'printReceipt', false,
      'expectedOrder', jsonb_build_object('totalCents', 1500, 'paidCents', 0)));
    raise exception 'precondition without dueCents accepted';
  exception when sqlstate '22023' then null; end;
  begin
    perform nohut_private.validate_command_payload('record_payment', jsonb_build_object(
      'expectedRevision', 0, 'orderId', 7, 'action', 'pay', 'amountCents', 1500, 'confirmed', true,
      'method', 'Nakit', 'printReceipt', false,
      'expectedOrder', jsonb_build_object('totalCents', 1500, 'paidCents', 0, 'dueCents', 1500, 'name', 'x')));
    raise exception 'precondition with extra key accepted';
  exception when sqlstate '22023' then null; end;
  begin
    perform nohut_private.validate_command_payload('delete_order', jsonb_build_object(
      'expectedRevision', 0, 'orderId', 7, 'action', 'delete', 'confirmed', true, 'reason', 'x',
      'expectedOrder', jsonb_build_object('totalCents', 1500, 'paidCents', 0, 'dueCents', 1500)));
    raise exception 'delete with precondition accepted';
  exception when sqlstate '22023' then null; end;
  begin
    perform nohut_private.validate_command_payload('create_order', jsonb_build_object(
      'expectedRevision', 0, 'source', 'Gel-Al', 'lines', jsonb_build_array(jsonb_build_object('productId', 1, 'qty', 1)),
      'expectedOrder', jsonb_build_object('totalCents', 1, 'paidCents', 0, 'dueCents', 1)));
    raise exception 'create with precondition accepted';
  exception when sqlstate '22023' then null; end;
end
$t$;
