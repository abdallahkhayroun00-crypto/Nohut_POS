-- Synthetic regression for 20261130140433: legacy detailed purchases without
-- subtotal/discount are accepted only when the recorded total equals
-- round(quantity_milli * unit_price_kurus / 1000); explicit metadata keeps
-- its strict check.
\set ON_ERROR_STOP on
begin;
do $$
declare
  r uuid := gen_random_uuid();
  base jsonb := '{"purchase_id":"11000000-0000-4000-8000-000000000001","local_id":1,"business_day":"2026-11-01",
    "title":"Synthetic chickpeas","record_type":"detailed","unit":"kg","quantity_milli":2500,"unit_price_kurus":401,
    "total_kurus":1003,"payment_method":"Nakit","voided":false,"created_at":"2026-11-01T12:00:00Z"}';
  bad jsonb;
  n int := 0;
  legacy_row jsonb;
  explicit_row jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r);

  -- Legacy, exact rounded total (2.5 * 401 = 1002.5 -> 1003): accepted, metadata stays absent.
  perform nohut_private.apply_typed_finance(r, 2, jsonb_build_object(
    'source_updated_at', '2026-11-27T12:00:00Z',
    'rows', jsonb_build_array(jsonb_build_object('table', 'material_purchases', 'data', base))));
  assert (select total_kurus = 1003 and subtotal_kurus is null and discount_kurus is null
            from nohut_private.material_purchases where restaurant_id = r), 'legacy purchase stored unchanged';

  -- Explicit subtotal and discount: valid one accepted.
  legacy_row := jsonb_build_object('table', 'material_purchases', 'data', base);
  explicit_row := jsonb_build_object('table', 'material_purchases', 'data',
      base || '{"purchase_id":"11000000-0000-4000-8000-000000000002","local_id":2,
                "subtotal_kurus":1003,"discount_kurus":3,"total_kurus":1000}');
  perform nohut_private.apply_typed_finance(r, 3, jsonb_build_object(
    'source_updated_at', '2026-11-27T12:01:00Z', 'rows', jsonb_build_array(legacy_row, explicit_row)));

  -- Refused: legacy off by one, legacy with only one metadata field, explicit mismatches.
  foreach bad in array array[
    base || '{"total_kurus":1002}',
    base || '{"total_kurus":1004}',
    base || '{"subtotal_kurus":1003}' || '{"total_kurus":1000}',
    base || '{"discount_kurus":3}' || '{"total_kurus":1000}',
    base || '{"subtotal_kurus":1003,"discount_kurus":3,"total_kurus":1003}',
    base || '{"subtotal_kurus":1000,"discount_kurus":0,"total_kurus":1000}',
    base - 'quantity_milli'
  ] loop
    n := n + 1;
    begin
      perform nohut_private.apply_typed_finance(r, 10 + n, jsonb_build_object(
        'source_updated_at', '2026-11-27T13:00:00Z',
        'rows', jsonb_build_array(legacy_row, explicit_row, jsonb_build_object('table', 'material_purchases', 'data',
          bad || jsonb_build_object('purchase_id', format('12000000-0000-4000-8000-%s', lpad(n::text, 12, '0')),
                                    'local_id', 100 + n)))));
      raise exception 'invalid purchase % accepted', n;
    exception when invalid_parameter_value then null;
    end;
  end loop;
  assert (select count(*) from nohut_private.material_purchases where restaurant_id = r) = 2;

  -- Quick purchases keep their own check.
  begin
    perform nohut_private.apply_typed_finance(r, 30, jsonb_build_object(
      'source_updated_at', '2026-11-27T14:00:00Z',
      'rows', jsonb_build_array(legacy_row, explicit_row, jsonb_build_object('table', 'material_purchases', 'data',
        '{"purchase_id":"13000000-0000-4000-8000-000000000001","local_id":50,"business_day":"2026-11-01",
          "title":"Quick","record_type":"quick","total_kurus":1201,"amounts_kurus":[500,700],
          "payment_method":"Nakit","voided":false,"created_at":"2026-11-01T12:00:00Z"}'::jsonb))));
    raise exception 'quick mismatch accepted';
  exception when invalid_parameter_value then null;
  end;
end $$;
rollback;
