alter table nohut_private.reservation_inbox add column revision integer not null default 0,add column proposal jsonb,add column decision text;
create table nohut_private.booking_lookup_limits(bucket text primary key, since timestamptz not null, hits int not null);
alter table nohut_private.booking_lookup_limits enable row level security;
alter table nohut_private.booking_lookup_limits force row level security;
revoke all on nohut_private.booking_lookup_limits from public,anon,authenticated;
create function public.nohut_reservation_v2(p jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare a text:=p->>'action'; r nohut_private.reservation_inbox; x jsonb; d jsonb; who uuid; n integer; dt timestamptz; ns integer[]; k text;
begin
 if a in ('list','confirmed','cancelled','declined','accept','reject') then
  who:=(p->>'actor')::uuid;
  if not exists(select from nohut_private.app_users where user_id=who and active and is_owner and deactivated_at is null) then raise exception 'denied';end if;
  if a='list' then
   x:=public.nohut_reservation_v1(p);
   return coalesce((select jsonb_agg(j||jsonb_build_object('proposal',b.proposal,'revision',b.revision) order by b.proposal is null,b.starts_at) from jsonb_array_elements(x) j join nohut_private.reservation_inbox b on b.id=(j->>'id')::uuid),'[]');
  end if;
  perform pg_advisory_xact_lock(62077125);
  select * into strict r from nohut_private.reservation_inbox where id=(p->>'id')::uuid for update;
  if r.revision is distinct from coalesce((p->>'revision')::int,0) then raise exception 'stale';end if;
  if a in ('confirmed','cancelled','declined') then
   if r.proposal is not null then raise exception 'stale';end if;
   return public.nohut_reservation_v1(p);
  end if;
  d:=r.proposal;
  if d is null or r.state not in ('pending','confirmed') then raise exception 'stale';end if;
  if a='accept' then
   if d->>'kind'='cancel' then
    update nohut_private.reservation_inbox set state='cancelled' where id=r.id;
   else
    dt:=(d->>'slot')::timestamptz;
    ns:=array(select value::int from jsonb_array_elements_text(d->'tables'));
    if dt<=now() or exists(select from nohut_private.reservation_inbox b where b.id<>r.id and b.state='confirmed' and b.seats && ns and b.starts_at<dt+interval '90 minutes' and b.starts_at>dt-interval '90 minutes') then raise exception 'conflict';end if;
    update nohut_private.reservation_inbox set starts_at=dt,seats=ns,food=d->'food',party=(d->>'party')::int,together=(d->>'join')::boolean where id=r.id;
   end if;
  end if;
  update nohut_private.reservation_inbox set revision=revision+1,proposal=null,decision=a||'_'||(d->>'kind'),reviewed_at=now(),reviewed_by=who where id=r.id;
  insert into nohut_private.reservation_events(request_id,action,staff) values(r.id,a||'_'||(d->>'kind'),who);
  return jsonb_build_object('ok',true);
 end if;
 if a in ('create','status','availability') then
  x:=public.nohut_reservation_v1(p);
  if a='availability' then return x;end if;
  select * into strict r from nohut_private.reservation_inbox where token_hash=p->>'hash';
 elsif a in ('lookup','edit','cancel','editAvailability') then
  if a in ('edit','cancel') then perform pg_advisory_xact_lock(62077125);end if;
  if p->>'ref' !~ '^[A-F0-9]{8}$' or p->>'phone' !~ '^\+[1-9][0-9]{7,14}$' then raise exception 'invalid';end if;
  foreach k in array array['ref:'||(p->>'ref'),'source:'||(p->>'source')] loop
   insert into nohut_private.booking_lookup_limits as b values(k,now(),1)
    on conflict(bucket) do update set since=case when b.since<now()-interval '10 minutes' then now() else b.since end,hits=case when b.since<now()-interval '10 minutes' then 1 else b.hits+1 end returning hits into n;
   if n>(case when k like 'ref:%' then 30 else 180 end) then return '{"error":"limit"}';end if;
  end loop;
  delete from nohut_private.booking_lookup_limits where since<now()-interval '1 day';
  begin
   select * into strict r from nohut_private.reservation_inbox where upper(left(id::text,8))=p->>'ref' and phone=p->>'phone' and starts_at>now()-interval '1 day';
  exception when no_data_found or too_many_rows then return '{"error":"lookup"}';end;
  if a<>'lookup' then
   if r.state not in ('confirmed','pending') or r.starts_at<=now() or r.proposal is not null or r.revision is distinct from (p->>'revision')::int then raise exception 'stale';end if;
   if a in ('edit','editAvailability') then
    perform public.nohut_reservation_v1(jsonb_build_object('action','availability','slot',p->>'slot'));
    dt:=(p->>'slot')::timestamp at time zone 'Europe/Istanbul';
    select array(select distinct unnest(b.seats) from nohut_private.reservation_inbox b where b.id<>r.id and b.state='confirmed' and b.starts_at<dt+interval '90 min' and b.starts_at>dt-interval '90 min') into ns;
    if a='editAvailability' then return jsonb_build_object('busy',ns);end if;
    if ns && array(select value::int from jsonb_array_elements_text(p->'tables')) then raise exception 'conflict';end if;
    ns:=array(select distinct value::int from jsonb_array_elements_text(p->'tables') order by 1);
    if cardinality(ns)=0 or not(ns <@ array[1,2,3,4,5]) or (p->>'party')::integer not between 1 and 99 or jsonb_array_length(p->'food')>55 then raise exception 'invalid';end if;
    d:=jsonb_build_object('kind','edit','slot',dt,'tables',ns,'party',p->'party','food',p->'food','join',p->'join');
   else d:='{"kind":"cancel"}';end if;
   update nohut_private.reservation_inbox set proposal=d,decision=null,revision=revision+1 where id=r.id returning * into r;
   insert into nohut_private.reservation_events(request_id,action) values(r.id,'requested_'||a);
  end if;
 else raise exception 'denied';end if;
 return jsonb_build_object('reference',upper(left(r.id::text,8)),'slot',r.starts_at,'party',r.party,'tables',r.seats,'state',r.state,'food',r.food,'join',r.together,'revision',r.revision,'proposal',r.proposal,'decision',r.decision);
end $$;
revoke all on function public.nohut_reservation_v2(jsonb) from public,anon,authenticated;
grant execute on function public.nohut_reservation_v2(jsonb) to service_role;