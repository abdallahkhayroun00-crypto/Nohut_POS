-- Returning guests (owner 2026-12-18, chose full-name autofill on the card):
-- the public page sends the phone first; a known number gets the name of its
-- latest booking. Limited per source (10 numbers an hour) so the page cannot
-- be used to collect names.
create table nohut_private.reservation_name_lookups(
  id bigserial primary key,
  source text not null check (length(source) = 64),
  at timestamptz not null default now());
create index on nohut_private.reservation_name_lookups(source, at);
alter table nohut_private.reservation_name_lookups enable row level security;
alter table nohut_private.reservation_name_lookups force row level security;
revoke all on nohut_private.reservation_name_lookups from public, anon, authenticated, service_role;

create function public.nohut_reservation_guest_name_v1(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n text;
begin
  if coalesce(p->>'phone', '') !~ '^\+[1-9][0-9]{7,14}$' or coalesce(p->>'source', '') !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('status', 'invalid');
  end if;
  delete from nohut_private.reservation_name_lookups where at < now() - interval '1 day';
  if (select count(*) from nohut_private.reservation_name_lookups
       where source = p->>'source' and at > now() - interval '1 hour') >= 10 then
    return jsonb_build_object('status', 'limit');
  end if;
  insert into nohut_private.reservation_name_lookups(source) values (p->>'source');
  select full_name into n from nohut_private.reservation_inbox
   where phone = p->>'phone' and full_name <> 'Guest Edit' order by created_at desc limit 1;
  return jsonb_build_object('status', 'ok', 'name', n);
end $$;
revoke all on function public.nohut_reservation_guest_name_v1(jsonb) from public, anon, authenticated;
grant execute on function public.nohut_reservation_guest_name_v1(jsonb) to service_role;
