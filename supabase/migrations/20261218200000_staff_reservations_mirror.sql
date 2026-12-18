-- Restaurant-made bookings (NF-XXXX: phone / WhatsApp / Instagram / Yerinde)
-- become findable on the guest page (owner 2026-12-18, card "Yes, minimal
-- data"). Windows mirrors ONLY number, time, party, tables, status and a
-- keyed hash of the phone. No name, no raw phone is stored in the cloud.
-- The HMAC key lives in Supabase Vault (created here where Vault exists;
-- plain Postgres CI has no Vault, so phone hashing is refused there).
do $v$ begin
  if to_regnamespace('vault') is not null then
    execute $q$select vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'nohut_phone_pepper',
      'HMAC key for staff booking phone hashes')
     where not exists (select 1 from vault.secrets where name = 'nohut_phone_pepper')$q$;
  end if;
end $v$;

create table nohut_private.staff_reservations (
  restaurant_id uuid not null references nohut_private.restaurants(restaurant_id),
  ref text not null check (ref ~ '^NF-[A-Z2-9]{4}$'),
  starts_at timestamptz not null,
  party int not null check (party between 1 and 200),
  tables int[] not null default '{}',
  state text not null check (state in ('pending','confirmed','arrived','completed','cancelled','declined','expired','absent')),
  phone_hash text check (phone_hash ~ '^[0-9a-f]{64}$'),
  updated_at timestamptz not null default now(),
  primary key (restaurant_id, ref));
create index staff_reservations_phone on nohut_private.staff_reservations (phone_hash) where phone_hash is not null;
alter table nohut_private.staff_reservations enable row level security;
alter table nohut_private.staff_reservations force row level security;
revoke all on nohut_private.staff_reservations from public, anon, authenticated, service_role;

create function nohut_private.phone_hash(ph text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare k text;
begin
  if to_regnamespace('vault') is not null then
    execute $q$select decrypted_secret from vault.decrypted_secrets where name = 'nohut_phone_pepper' limit 1$q$ into k;
  end if;
  if k is null or k = '' then raise exception 'phone_pepper_missing' using errcode = '55000'; end if;
  return encode(extensions.hmac(ph, k, 'sha256'), 'hex');
end $$;
revoke all on function nohut_private.phone_hash(text) from public, anon, authenticated;

-- Windows sends the whole current set (bookings from 2 days ago onwards);
-- rows in that window that the POS no longer has (Sil) are removed.
create function public.nohut_agent_staff_reservations(p_token text, p_payload jsonb)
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
      tables = excluded.tables, state = excluded.state, phone_hash = excluded.phone_hash, updated_at = now();
    refs := refs || (x->>'ref');
  end loop;
  delete from nohut_private.staff_reservations s where s.restaurant_id = ag.restaurant_id
    and s.starts_at > now() - interval '2 days' and not (s.ref = any(refs));
  return jsonb_build_object('status', 'ok', 'count', cardinality(refs));
end $$;
revoke all on function public.nohut_agent_staff_reservations(text, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.nohut_agent_staff_reservations(text, jsonb) to anon, authenticated;

-- Guest find v2 = v1 plus NF-XXXX numbers and staff bookings by phone hash.
create function public.nohut_reservation_find_v2(p jsonb) returns jsonb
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
      'party', s.party, 'tables', to_jsonb(s.tables), 'state', s.state, 'staff', true), 'items', '[]'::jsonb);
  end if;

  if ref <> '' then
    select * into r from nohut_private.reservation_inbox
     where upper(left(id::text, 8)) = ref and starts_at > now() - interval '1 day'
     order by starts_at desc limit 1;
    if not found then return '{"error":"lookup"}'; end if;
    return jsonb_build_object('active', jsonb_build_object('reference', upper(left(r.id::text, 8)),
      'slot', r.starts_at, 'party', r.party, 'tables', r.seats, 'state', r.state, 'food', r.food,
      'join', r.together, 'revision', r.revision, 'proposal', r.proposal, 'decision', r.decision), 'items', '[]'::jsonb);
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
    select jsonb_build_object('reference', x.ref, 'slot', x.starts_at, 'party', x.party,
             'tables', to_jsonb(x.tables), 'state', x.state, 'staff', true), x.starts_at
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
revoke all on function public.nohut_reservation_find_v2(jsonb) from public, anon, authenticated;
grant execute on function public.nohut_reservation_find_v2(jsonb) to service_role;
