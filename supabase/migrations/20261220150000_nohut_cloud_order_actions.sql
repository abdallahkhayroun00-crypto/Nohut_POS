-- Cloud order actions (pay, split, move, close, edit, print) never reached the
-- POS successfully:
--  1. The cloud snapshot has no Windows revision (it is 0), and Windows ran
--     these actions only at the exact current revision, so every one was a
--     conflict. The phone now sends an optional `expectedOrder` precondition
--     ({totalCents, paidCents, dueCents, table?}) as the snapshot showed the
--     order; Windows runs the action only if the order is still exactly so.
--  2. "Fiş Yazdır" (print_payment_receipt / printOrder) and "İndirim %"
--     (record_payment / discount) were refused here with 'action mismatch'
--     although the phone shows both buttons and Windows supports both.
--
-- Validation only: no order, payment or account row is read, changed or
-- deleted. Patched in place from the LIVE definition with anchors that must
-- match exactly once.
do $mig$
declare
  def text;
  n int;
  patch record;
begin
  for patch in
    select * from (values
      (E'        if action not in (''pay'',''payMixed'',''payProducts'') or action is null then raise exception ''action mismatch'' using errcode = ''22023''; end if;\n        required_fields := required_fields || ''{"amountCents":"integer","confirmed":"boolean"}'';\n        optional_fields := ''{"guestId":"nullable_integer","receivedCents":"nullable_integer"}'';\n        if action = ''payMixed'' then required_fields := required_fields || ''{"cashCents":"integer","printReceipt":"boolean"}'';\n        else required_fields := required_fields || ''{"method":"string"}''; end if;\n        if action = ''pay'' then required_fields := required_fields || ''{"printReceipt":"boolean"}''; end if;\n        if action = ''payProducts'' then required_fields := required_fields || ''{"shares":"object"}''; optional_fields := optional_fields || ''{"cashCents":"nullable_integer"}''; end if;',
       E'        if action = ''discount'' then\n          required_fields := required_fields || ''{"percent":"integer"}'';\n          optional_fields := ''{"reason":"string"}'';\n        elsif action not in (''pay'',''payMixed'',''payProducts'') or action is null then raise exception ''action mismatch'' using errcode = ''22023'';\n        else\n        required_fields := required_fields || ''{"amountCents":"integer","confirmed":"boolean"}'';\n        optional_fields := ''{"guestId":"nullable_integer","receivedCents":"nullable_integer"}'';\n        if action = ''payMixed'' then required_fields := required_fields || ''{"cashCents":"integer","printReceipt":"boolean"}'';\n        else required_fields := required_fields || ''{"method":"string"}''; end if;\n        if action = ''pay'' then required_fields := required_fields || ''{"printReceipt":"boolean"}''; end if;\n        if action = ''payProducts'' then required_fields := required_fields || ''{"shares":"object"}''; optional_fields := optional_fields || ''{"cashCents":"nullable_integer"}''; end if;\n        end if;'),
      (E'        if action is distinct from ''printProductPayment'' then raise exception ''action mismatch'' using errcode = ''22023''; end if;\n        required_fields := required_fields || ''{"paymentId":"string"}'';',
       E'        if action = ''printOrder'' then null;\n        elsif action is distinct from ''printProductPayment'' then raise exception ''action mismatch'' using errcode = ''22023'';\n        else required_fields := required_fields || ''{"paymentId":"string"}''; end if;'),
      (E'  perform nohut_private.command_shape(p, required_fields, optional_fields);',
       E'  if p_action in (''record_payment'',''split_bill'',''move_order'',''close_order'',''mark_delivered'',''edit_order_line'',''print_payment_receipt'') then\n    optional_fields := optional_fields || ''{"expectedOrder":"object"}'';\n  end if;\n  perform nohut_private.command_shape(p, required_fields, optional_fields);\n  if p ? ''expectedOrder'' then\n    perform nohut_private.command_shape(p->''expectedOrder'', ''{"totalCents":"integer","paidCents":"integer","dueCents":"integer"}'', ''{"table":"nullable_integer"}'');\n    if (p->''expectedOrder''->>''totalCents'')::bigint not between 0 and 100000000000\n      or (p->''expectedOrder''->>''paidCents'')::bigint not between 0 and 100000000000\n      or (p->''expectedOrder''->>''dueCents'')::bigint not between -100000000000 and 100000000000 then\n      raise exception ''invalid order precondition'' using errcode = ''22023'';\n    end if;\n  end if;\n  if p_action = ''record_payment'' and action = ''discount'' and (\n      (p->>''percent'')::bigint not between 0 and 100 or length(coalesce(p->>''reason'', '''')) > 200) then\n    raise exception ''invalid discount'' using errcode = ''22023'';\n  end if;')
    ) v(anchor, replacement)
  loop
    def := pg_get_functiondef('nohut_private.validate_command_payload(text,jsonb)'::regprocedure);
    n := (length(def) - length(replace(def, patch.anchor, ''))) / length(patch.anchor);
    if n <> 1 then
      raise exception 'anchor found % times: %', n, left(patch.anchor, 120);
    end if;
    execute replace(def, patch.anchor, patch.replacement);
  end loop;
end
$mig$;
