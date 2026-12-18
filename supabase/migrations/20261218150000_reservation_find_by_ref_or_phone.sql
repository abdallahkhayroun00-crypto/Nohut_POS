-- Guest lookup with ONE identifier (owner 2026-12-18): the reservation number
-- alone, or the phone number alone. With the phone the guest sees the active
-- booking and the older ones as history. Rate limited per caller (IP hash) and
-- per phone / reference so numbers cannot be walked.
create function public.nohut_reservation_find_v1(p jsonb) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  ref text := upper(coalesce(p->>'ref', ''));
  ph text := coalesce(p->>'phone', '');
  k text; n int; r nohut_private.reservation_inbox; act jsonb; items jsonb;
begin
  if ref <> '' and ref !~ '^[A-F0-9]{8}$' then return '{"error":"invalid"}'; end if;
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

  if ref <> '' then
    select * into r from nohut_private.reservation_inbox
     where upper(left(id::text, 8)) = ref and starts_at > now() - interval '1 day'
     order by starts_at desc limit 1;
  else
    -- Active = the next booking that is still on (or started in the last 3 h).
    select * into r from nohut_private.reservation_inbox
     where phone = ph and state in ('pending', 'confirmed') and starts_at > now() - interval '3 hours'
     order by starts_at limit 1;
  end if;

  if found then
    act := jsonb_build_object('reference', upper(left(r.id::text, 8)), 'slot', r.starts_at, 'party', r.party,
      'tables', r.seats, 'state', r.state, 'food', r.food, 'join', r.together, 'revision', r.revision,
      'proposal', r.proposal, 'decision', r.decision);
  end if;

  if ph <> '' then
    select coalesce(jsonb_agg(x order by x->>'slot' desc), '[]'::jsonb) into items from (
      select jsonb_build_object('reference', upper(left(h.id::text, 8)), 'slot', h.starts_at, 'party', h.party,
               'tables', h.seats, 'state', h.state, 'food', h.food) x
        from nohut_private.reservation_inbox h where h.phone = ph
       order by h.starts_at desc limit 30) s;
    if act is null and jsonb_array_length(items) = 0 then return '{"error":"lookup"}'; end if;
    return jsonb_build_object('active', act, 'items', items);
  end if;

  if act is null then return '{"error":"lookup"}'; end if;
  return jsonb_build_object('active', act, 'items', '[]'::jsonb);
end $$;
revoke all on function public.nohut_reservation_find_v1(jsonb) from public, anon, authenticated;
grant execute on function public.nohut_reservation_find_v1(jsonb) to service_role;
