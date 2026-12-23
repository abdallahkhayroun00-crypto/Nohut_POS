begin;

-- A POS that lost its last local writes gets the confirmed phone commands
-- back (sync_recovery.dart), but not the random ids it had given those salary
-- rows for the cloud. The same payment then arrives under a new id and the
-- unique source reference refuses the whole upload. The record keeps the id
-- the cloud already has; every other fact is still compared as before, so a
-- changed payment is refused and none is written twice.
create function nohut_private.keep_payroll_ids(p_restaurant uuid, p_payload jsonb) returns jsonb
language plpgsql stable set search_path = '' as $$
declare ids jsonb; reviews jsonb;
begin
  if jsonb_typeof(p_payload->'rows') is distinct from 'array' then return p_payload; end if;
  select coalesce(jsonb_object_agg(r->'data'->>'payment_id', p.payment_id), '{}'::jsonb) into ids
    from jsonb_array_elements(p_payload->'rows') r
    join nohut_private.payroll_payments p on p.restaurant_id = p_restaurant
     and p.source_reference = r->'data'->>'source_reference'
   where r->>'table' = 'payroll_payments' and r->'data'->>'payment_id' is not null
     and p.payment_id::text <> r->'data'->>'payment_id';
  select coalesce(jsonb_object_agg(r->'data'->>'review_id', w.review_id), '{}'::jsonb) into reviews
    from jsonb_array_elements(p_payload->'rows') r
    join nohut_private.employee_source_ids e on e.restaurant_id = p_restaurant
     and e.local_id::text = r->'data'->>'employee_local_id'
    join nohut_private.payroll_reviews w on w.restaurant_id = p_restaurant and w.employee_id = e.employee_id
     and w.week_start::text = r->'data'->>'week_start'
     and w.recorded_at = nohut_private.shift_timestamp(r->'data'->'recorded_at')
   where r->>'table' = 'payroll_reviews' and r->'data'->>'review_id' is not null
     and w.review_id::text <> r->'data'->>'review_id';
  if ids = '{}'::jsonb and reviews = '{}'::jsonb then return p_payload; end if;
  return jsonb_set(p_payload, '{rows}', (
    select jsonb_agg(case
        when r->>'table' = 'payroll_payments' and (ids ? (r->'data'->>'payment_id') or ids ? (r->'data'->>'reverses_id')) then
          jsonb_set(r, '{data}', (r->'data')
            || case when ids ? (r->'data'->>'payment_id') then jsonb_build_object('payment_id', ids->(r->'data'->>'payment_id')) else '{}'::jsonb end
            || case when ids ? (r->'data'->>'reverses_id') then jsonb_build_object('reverses_id', ids->(r->'data'->>'reverses_id')) else '{}'::jsonb end)
        when r->>'table' = 'payroll_reviews' and reviews ? (r->'data'->>'review_id') then
          jsonb_set(r, '{data,review_id}', reviews->(r->'data'->>'review_id'))
        else r end order by n)
      from jsonb_array_elements(p_payload->'rows') with ordinality x(r, n)));
end $$;
revoke all on function nohut_private.keep_payroll_ids(uuid, jsonb) from public, anon, authenticated, service_role;

create or replace function nohut_private.apply_typed_finance(p_restaurant uuid, p_revision bigint, p_payload jsonb)
returns void language sql set search_path = '' as $$
  select nohut_private.apply_typed_projection(p_restaurant, p_revision, 'finance', nohut_private.keep_payroll_ids(p_restaurant, p_payload))
$$;

commit;
