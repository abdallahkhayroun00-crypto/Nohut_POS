create table nohut_private.reservation_inbox(
 id uuid primary key default gen_random_uuid(),
 token_hash text not null unique check(length(token_hash)=64),
 created_at timestamptz not null default now(), starts_at timestamptz not null,
 party integer not null check(party between 1 and 99),
 seats integer[] not null, together boolean not null,
 full_name text not null check(length(full_name) between 3 and 90),
 phone text not null check(phone ~ '^\+[1-9][0-9]{7,14}$'),
 food jsonb not null, state text not null default 'pending' check(state in ('pending','confirmed','declined','cancelled')),
 reviewed_by uuid, reviewed_at timestamptz, pos_reference text);
create index reservation_inbox_slots on nohut_private.reservation_inbox(starts_at,state);
alter table nohut_private.reservation_inbox enable row level security;
revoke all on nohut_private.reservation_inbox from public,anon,authenticated;
create table nohut_private.reservation_events(
 id bigint generated always as identity primary key, request_id uuid not null references nohut_private.reservation_inbox(id),
 happened_at timestamptz not null default now(), action text not null, staff uuid);
alter table nohut_private.reservation_events enable row level security;
revoke all on nohut_private.reservation_events from public,anon,authenticated;
create function public.nohut_reservation_v1(p jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare
 a text:=p->>'action'; t text:=p->>'hash'; dt timestamptz; slot timestamp; ns int[]; r nohut_private.reservation_inbox; actor uuid; ref text;
begin
 if a in ('list','confirmed','declined','cancelled') then
   actor:=(p->>'actor')::uuid;
   if actor is null or not exists(select from nohut_private.app_users where user_id=actor and active and is_owner and deactivated_at is null) then raise exception 'denied';end if;
   if a='list' then
     return coalesce((select jsonb_agg(to_jsonb(q) order by q.starts_at) from
       (select id,starts_at,party,seats,together,full_name,phone,food,state,pos_reference from nohut_private.reservation_inbox
         where starts_at>now()-interval '1 day' order by starts_at limit 250) q),'[]');
   end if;
   perform pg_advisory_xact_lock(62077125);
   select * into strict r from nohut_private.reservation_inbox where id=(p->>'id')::uuid for update;
   if r.state=a then return jsonb_build_object('state',a);end if;
   if not ((r.state='pending' and a in ('confirmed','declined')) or (r.state='confirmed' and a='cancelled')) then raise exception 'conflict';end if;
   if a='confirmed' then
     ref:=trim(p->>'reference');
     if coalesce(length(ref),0) not between 2 and 60 or r.starts_at<=now() or cardinality(r.seats)=0 then raise exception 'reference';end if;
     if exists(select from nohut_private.reservation_inbox where state='confirmed' and seats && r.seats and starts_at < r.starts_at+interval '90 min' and starts_at>r.starts_at-interval '90 min') then raise exception 'conflict';end if;
   end if;
   update nohut_private.reservation_inbox set state=a,reviewed_at=now(),reviewed_by=actor,pos_reference=coalesce(ref,pos_reference) where id=r.id;
   insert into nohut_private.reservation_events(request_id,action,staff) values(r.id,a,actor);
   return jsonb_build_object('state',a);
 end if;
 if a in ('create','availability') then
   slot:=(p->>'slot')::timestamp;
   dt:=slot at time zone 'Europe/Istanbul';
   if dt is null or dt<=now() or dt>now()+interval '90 days' or extract(isodow from slot)=1 or extract(hour from slot) not between 11 and 20 or extract(minute from slot) not in (0,30) or extract(second from slot)<>0 then raise exception 'slot';end if;
   if a='availability' then
     return jsonb_build_object('busy',array(select distinct unnest(seats) from nohut_private.reservation_inbox where state='confirmed' and starts_at<dt+interval '90 min' and starts_at>dt-interval '90 min'));
   end if;
 end if;
 if t is null or t !~ '^[0-9a-f]{64}$' then raise exception 'invalid';end if;
 if a='create' then
   perform pg_advisory_xact_lock(62077125);
   select * into r from nohut_private.reservation_inbox where token_hash=t;
   if not found then
     ns:=array(select distinct value::int from jsonb_array_elements_text(p->'tables') order by 1);
     if cardinality(ns)=0 or not(ns <@ array[1,2,3,4,5]) or jsonb_typeof(p->'food')<>'array' or jsonb_array_length(p->'food')>55 then raise exception 'invalid';end if;
     if exists(select from nohut_private.reservation_inbox where state='confirmed' and seats && ns and starts_at<dt+interval '90 min' and starts_at>dt-interval '90 min') then raise exception 'conflict';end if;
     if (select count(*) from nohut_private.reservation_inbox where created_at>now()-interval '10 minutes')>=40 or
        (select count(*) from nohut_private.reservation_inbox where phone=p->>'phone' and created_at>now()-interval '1 hour')>=3 then raise exception 'limit';end if;
     insert into nohut_private.reservation_inbox(token_hash,starts_at,party,seats,together,full_name,phone,food)
       values(t,dt,(p->>'party')::int,ns,(p->>'join')::boolean,trim(p->>'name'),p->>'phone',p->'food') returning * into r;
     insert into nohut_private.reservation_events(request_id,action) values(r.id,'pending');
   end if;
 elsif a='status' then
   select * into strict r from nohut_private.reservation_inbox where token_hash=t;
 else raise exception 'denied';end if;
 return jsonb_build_object('state',r.state,'reference',upper(left(r.id::text,8)),'slot',r.starts_at,'party',r.party,'tables',r.seats);
end $$;
revoke all on function public.nohut_reservation_v1(jsonb) from public,anon,authenticated;
grant execute on function public.nohut_reservation_v1(jsonb) to service_role;