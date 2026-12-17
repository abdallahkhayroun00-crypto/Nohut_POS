create function public.nohut_reference_status_v1(p jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare k text; n int; v text;
begin
 if coalesce(p->>'ref','') !~ '^[A-F0-9]{8}$' or coalesce(p->>'source','') !~ '^[a-f0-9]{64}$' then return '{"error":"lookup"}';end if;
 k:='status:'||(p->>'source');
 insert into nohut_private.booking_lookup_limits as b values(k,now(),1)
 on conflict(bucket) do update set since=case when b.since<now()-interval '10 minutes' then now() else b.since end,hits=case when b.since<now()-interval '10 minutes' then 1 else b.hits+1 end returning hits into n;
 if n>30 then return '{"error":"limit"}';end if;
 select case when count(*)=1 then min(state) end into v from nohut_private.reservation_inbox where upper(left(id::text,8))=p->>'ref' and starts_at>now()-interval '1 day';
 if v is null then return '{"error":"lookup"}';end if;
 return jsonb_build_object('state',v);
end $$;
revoke all on function public.nohut_reference_status_v1(jsonb) from public,anon,authenticated;
grant execute on function public.nohut_reference_status_v1(jsonb) to service_role;