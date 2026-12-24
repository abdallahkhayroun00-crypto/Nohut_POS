-- The POS replays a confirmed salary payment after a loss and gives it a new
-- cloud id: the same payment stays one row, a changed one is still refused.
\set ON_ERROR_STOP on
begin;
do $$
declare r uuid:=gen_random_uuid(); p jsonb; again jsonb; bad jsonb; n int;
begin
  insert into nohut_private.restaurants(restaurant_id) values(r);
  perform nohut_private.apply_employee_projection(r,1,'[{"id":2,"name":"Synthetic staff","active":true}]');
  p:='{"source_updated_at":"2026-11-30T10:00:00Z","rows":[
    {"table":"payroll_payments","data":{"payment_id":"71111111-1111-4111-8111-111111111111","source_reference":"pp_a","employee_local_id":2,"employee_name_at_record":"Synthetic staff","week_start":"2026-11-23","paid_on":"2026-11-30","kind":"Ödeme","method":"Nakit","cash_kurus":30000,"bank_kurus":0,"amount_kurus":30000,"reverses_id":null,"note":"","recorded_at":"2026-11-30T09:00:00.123456Z","actor_label":"Synthetic"}},
    {"table":"payroll_reviews","data":{"review_id":"72222222-2222-4222-8222-222222222222","employee_local_id":2,"week_start":"2026-11-23","state":"Ödenmedi","note":"","recorded_at":"2026-11-30T08:00:00Z","actor_label":"Synthetic"}}
  ]}';
  perform nohut_private.apply_typed_finance(r,2,p);
  again:=jsonb_set(jsonb_set(p,'{rows,0,data,payment_id}','"81111111-1111-4111-8111-111111111111"'),
    '{rows,1,data,review_id}','"82222222-2222-4222-8222-222222222222"');
  bad:=jsonb_set(jsonb_set(again,'{rows,0,data,cash_kurus}','30001'),'{rows,0,data,amount_kurus}','30001');
  begin perform nohut_private.apply_typed_finance(r,3,bad);
    raise exception 'a changed payment was accepted'; exception when invalid_parameter_value then null; end;
  perform nohut_private.apply_typed_finance(r,3,again);
  perform nohut_private.apply_typed_finance(r,4,again);
  if (select array_agg(payment_id::text) from nohut_private.payroll_payments where restaurant_id=r) <> array['71111111-1111-4111-8111-111111111111']
    or (select array_agg(review_id::text) from nohut_private.payroll_reviews where restaurant_id=r) <> array['72222222-2222-4222-8222-222222222222'] then
    raise exception 'the payment was written twice or got another id'; end if;
  -- A later correction names the POS's own id; it must reverse the same row.
  again:=again||jsonb_build_object('rows',(again->'rows')||jsonb_build_array(jsonb_build_object('table','payroll_payments','data',
    (again#>'{rows,0,data}')||'{"payment_id":"83333333-3333-4333-8333-333333333333","source_reference":"pr_pp_a","kind":"Düzeltme","cash_kurus":-30000,"amount_kurus":-30000,"reverses_id":"81111111-1111-4111-8111-111111111111","note":"Synthetic","recorded_at":"2026-11-30T10:00:00Z"}'::jsonb)));
  perform nohut_private.apply_typed_finance(r,5,again);
  perform nohut_private.apply_typed_finance(r,6,again);
  select count(*) into n from nohut_private.payroll_payments where restaurant_id=r and reverses_id='71111111-1111-4111-8111-111111111111';
  if n<>1 or (select sum(amount_kurus) from nohut_private.payroll_payments where restaurant_id=r)<>0 then
    raise exception 'the correction lost its payment'; end if;
end $$;
rollback;
