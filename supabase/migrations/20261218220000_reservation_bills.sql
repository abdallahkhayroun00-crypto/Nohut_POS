-- Owner 2026-12-18: the guest sees what they had and can download the fiş.
-- Windows sends a booking's bill only once it is CLOSED: product lines,
-- discount and totals (no name, no tender details). Shown on the ticket found
-- by booking number or phone (same rate limits as find).
create table nohut_private.reservation_bills (
  restaurant_id uuid not null references nohut_private.restaurants(restaurant_id),
  ref text not null check (ref ~ '^(NF-[A-Z2-9]{4}|[A-F0-9]{8})$'),
  bill jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (restaurant_id, ref));
alter table nohut_private.reservation_bills enable row level security;
alter table nohut_private.reservation_bills force row level security;
revoke all on nohut_private.reservation_bills from public, anon, authenticated, service_role;

create function nohut_private.reservation_bill(p_ref text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select b.bill from nohut_private.reservation_bills b where b.ref = p_ref order by b.updated_at desc limit 1
$$;
revoke all on function nohut_private.reservation_bill(text) from public, anon, authenticated;

create or replace function public.nohut_agent_staff_reservations(p_token text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare ag nohut_private.windows_agents; x jsonb; refs text[] := '{}'; ph text;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  if jsonb_typeof(p_payload->'rows') is distinct from 'array' or jsonb_array_length(p_payload->'rows') > 400 then
    raise exception 'invalid_rows' using errcode = '22023'; end if;
  for x in select value from jsonb_array_elements(p_payload->'rows') loop
    ph := nullif(x->>'phone', '');
    if ph is not null and ph !~ '^\+[1-9][0-9]{7,14}$' then raise exception 'invalid_phone' using errcode = '22023'; end if;
    insert into nohut_private.staff_reservations as s (restaurant_id, ref, starts_at, party, tables, state, phone_hash, updated_at)
    values (ag.restaurant_id, x->>'ref', (x->>'slot')::timestamptz, (x->>'party')::int,
      coalesce((select array_agg(t::int) from jsonb_array_elements_text(coalesce(x->'tables', '[]')) t), '{}'),
      x->>'state', case when ph is null then null else nohut_private.phone_hash(ph) end, now())
    on conflict (restaurant_id, ref) do update set starts_at = excluded.starts_at, party = excluded.party,
      tables = excluded.tables, state = excluded.state, phone_hash = coalesce(excluded.phone_hash, s.phone_hash), updated_at = now();
    refs := refs || (x->>'ref');
  end loop;
  -- Closed bills of bookings (website or restaurant-made), lines + totals only.
  if jsonb_typeof(p_payload->'bills') = 'array' then
    if jsonb_array_length(p_payload->'bills') > 200 then raise exception 'invalid_bills' using errcode = '22023'; end if;
    for x in select value from jsonb_array_elements(p_payload->'bills') loop
      if coalesce(x->>'ref', '') !~ '^(NF-[A-Z2-9]{4}|[A-F0-9]{8})$' or jsonb_typeof(x->'lines') is distinct from 'array'
         or jsonb_array_length(x->'lines') > 200 or length(x::text) > 20000 then
        raise exception 'invalid_bill' using errcode = '22023'; end if;
      insert into nohut_private.reservation_bills as b (restaurant_id, ref, bill, updated_at)
      values (ag.restaurant_id, x->>'ref', jsonb_build_object(
        'lines', (select coalesce(jsonb_agg(jsonb_build_object('name', left(l->>'name', 80), 'qty', (l->>'qty')::int, 'cents', (l->>'cents')::bigint)), '[]')
                    from jsonb_array_elements(x->'lines') l),
        'closedAt', x->'closedAt', 'discountPercent', coalesce((x->>'discountPercent')::int, 0),
        'discountCents', coalesce((x->>'discountCents')::bigint, 0),
        'totalCents', (x->>'totalCents')::bigint, 'paidCents', coalesce((x->>'paidCents')::bigint, 0)), now())
      on conflict (restaurant_id, ref) do update set bill = excluded.bill, updated_at = now();
    end loop;
  end if;
  delete from nohut_private.staff_reservations s where s.restaurant_id = ag.restaurant_id
    and s.starts_at > now() - interval '2 days' and not (s.ref = any(refs));
  return jsonb_build_object('status', 'ok', 'count', cardinality(refs));
end $$;

create or replace function public.nohut_reservation_find_v2(p jsonb) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  ref text := upper(coalesce(p->>'ref', ''));
  ph text := coalesce(p->>'phone', '');
  nf text := upper(coalesce(p->>'ref', ''));
  hp text; k text; n int; r nohut_private.reservation_inbox; s nohut_private.staff_reservations;
  act jsonb; items jsonb;
begin
  if ref <> '' and ref !~ '^([A-F0-9]{8}|NF-[A-Z2-9]{4})$' then return '{"error":"invalid"}'; end if;
  if ph <> '' and ph !~ '^\+[1-9][0-9]{7,14}$' then return '{"error":"invalid"}'; end if;
  if (ref = '') = (ph = '') then return '{"error":"invalid"}'; end if;
  foreach k in array array['find:' || coalesce(p->>'source', 'other'),
                           case when ref <> '' then 'ref:' || ref else 'phone:' || ph end] loop
    insert into nohut_private.booking_lookup_limits as b values (k, now(), 1)
      on conflict (bucket) do update
        set since = case when b.since < now() - interval '10 minutes' then now() else b.since end,
            hits  = case when b.since < now() - interval '10 minutes' then 1 else b.hits + 1 end
      returning hits into n;
    if n > (case when k like 'find:%' then 60 else 40 end) then return '{"error":"limit"}'; end if;
  end loop;

  if ref like 'NF-%' then
    select * into s from nohut_private.staff_reservations x
     where x.ref = nf and x.starts_at > now() - interval '1 day'
     order by x.starts_at desc limit 1;
    if not found then return '{"error":"lookup"}'; end if;
    return jsonb_build_object('active', jsonb_build_object('reference', s.ref, 'slot', s.starts_at,
      'party', s.party, 'tables', to_jsonb(s.tables), 'state', s.state, 'staff', true,
      'linked', s.phone_hash is not null, 'bill', nohut_private.reservation_bill(s.ref)), 'items', '[]'::jsonb);
  end if;

  if ref <> '' then
    select * into r from nohut_private.reservation_inbox
     where upper(left(id::text, 8)) = ref and starts_at > now() - interval '1 day'
     order by starts_at desc limit 1;
    if not found then return '{"error":"lookup"}'; end if;
    return jsonb_build_object('active', jsonb_build_object('reference', upper(left(r.id::text, 8)),
      'slot', r.starts_at, 'party', r.party, 'tables', r.seats, 'state', r.state, 'food', r.food,
      'join', r.together, 'revision', r.revision, 'proposal', r.proposal, 'decision', r.decision,
      'bill', nohut_private.reservation_bill(upper(left(r.id::text, 8)))), 'items', '[]'::jsonb);
  end if;

  -- Phone: the next live booking of either kind, plus up to 30 as history.
  hp := nohut_private.phone_hash(ph);
  select a into act from (
    select jsonb_build_object('reference', upper(left(w.id::text, 8)), 'slot', w.starts_at, 'party', w.party,
             'tables', w.seats, 'state', w.state, 'food', w.food, 'join', w.together, 'revision', w.revision,
             'proposal', w.proposal, 'decision', w.decision) a, w.starts_at t
      from nohut_private.reservation_inbox w
     where w.phone = ph and w.state in ('pending', 'confirmed') and w.starts_at > now() - interval '3 hours'
    union all
    select jsonb_build_object('reference', upper(left(w.id::text, 8)), 'slot', w.starts_at, 'party', w.party,
             'tables', w.seats, 'state', w.state, 'food', w.food,
             'bill', nohut_private.reservation_bill(upper(left(w.id::text, 8)))), w.starts_at + interval '100 years'
      from nohut_private.reservation_inbox w
     where w.phone = ph and w.state in ('arrived', 'completed') and w.starts_at > now() - interval '1 day'
    union all
    select jsonb_build_object('reference', x.ref, 'slot', x.starts_at, 'party', x.party,
             'tables', to_jsonb(x.tables), 'state', x.state, 'staff', true, 'linked', true,
             'bill', nohut_private.reservation_bill(x.ref)), x.starts_at + interval '100 years'
      from nohut_private.staff_reservations x
     where x.phone_hash = hp and x.state = 'completed' and x.starts_at > now() - interval '1 day'
    union all
    select jsonb_build_object('reference', x.ref, 'slot', x.starts_at, 'party', x.party,
             'tables', to_jsonb(x.tables), 'state', x.state, 'staff', true, 'linked', true,
             'bill', nohut_private.reservation_bill(x.ref)), x.starts_at
      from nohut_private.staff_reservations x
     where x.phone_hash = hp and x.state in ('pending', 'confirmed', 'arrived') and x.starts_at > now() - interval '3 hours'
    order by t limit 1) q;
  select coalesce(jsonb_agg(h.a order by h.t desc), '[]'::jsonb) into items from (
    select a, t from (
      select jsonb_build_object('reference', upper(left(w.id::text, 8)), 'slot', w.starts_at, 'party', w.party,
               'tables', w.seats, 'state', w.state, 'food', w.food) a, w.starts_at t
        from nohut_private.reservation_inbox w where w.phone = ph
      union all
      select jsonb_build_object('reference', x.ref, 'slot', x.starts_at, 'party', x.party,
               'tables', to_jsonb(x.tables), 'state', x.state, 'staff', true), x.starts_at
        from nohut_private.staff_reservations x where x.phone_hash = hp) u
     order by t desc limit 30) h;
  if act is null and jsonb_array_length(items) = 0 then return '{"error":"lookup"}'; end if;
  return jsonb_build_object('active', act, 'items', items);
end $$;

