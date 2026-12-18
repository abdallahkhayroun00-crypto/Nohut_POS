-- Guest history (owner 2026-12-18): with the same phone number the guest sees
-- all of their reservations. Only after proving one booking (ticket token, or
-- reference + phone), so a phone number alone never reveals anything.
create function public.nohut_reservation_history_v1(p jsonb) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare ph text;
begin
  if p ? 'hash' then
    select phone into ph from nohut_private.reservation_inbox where token_hash = p->>'hash';
  elsif coalesce(p->>'ref', '') ~ '^[A-F0-9]{8}$' and coalesce(p->>'phone', '') ~ '^\+[1-9][0-9]{7,14}$' then
    select phone into ph from nohut_private.reservation_inbox
     where upper(left(id::text, 8)) = p->>'ref' and phone = p->>'phone' limit 1;
  end if;
  if ph is null then return jsonb_build_object('status', 'lookup'); end if;
  return jsonb_build_object('status', 'ok', 'items', coalesce((
    select jsonb_agg(x order by x->>'slot' desc) from (
      select jsonb_build_object('reference', upper(left(r.id::text, 8)), 'slot', r.starts_at, 'party', r.party,
               'tables', r.seats, 'state', r.state, 'food', r.food) x
        from nohut_private.reservation_inbox r where r.phone = ph
       order by r.starts_at desc limit 30) h), '[]'::jsonb));
end $$;
revoke all on function public.nohut_reservation_history_v1(jsonb) from public, anon, authenticated;
grant execute on function public.nohut_reservation_history_v1(jsonb) to service_role;
