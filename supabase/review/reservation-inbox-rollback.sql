begin;
do $$
declare slot text; q jsonb; a uuid; x jsonb; y jsonb; blocked boolean:=false;
begin
slot:=to_char((select d from generate_series((now() at time zone 'Europe/Istanbul')::date+2,(now() at time zone 'Europe/Istanbul')::date+5,'1 day') d where extract(isodow from d)<>1 limit 1),'YYYY-MM-DD')||'T17:00';
select user_id into strict a from nohut_private.app_users where is_owner and active;
q:=jsonb_build_object('action','create','slot',slot,'name','Synthetic Test','phone','+900000000000','party',4,'tables',array[3,4],'join',true,'food','[]'::jsonb,'hash',repeat('a',64));
x:=public.nohut_reservation_v1(q);
y:=public.nohut_reservation_v1(q||jsonb_build_object('hash',repeat('b',64),'tables',array[4]));
if x->>'state'<>'pending' or x ? 'phone' or x<>public.nohut_reservation_v1(q) then raise exception 'repeat';end if;
begin perform public.nohut_reservation_v1(jsonb_build_object('action','list','actor',gen_random_uuid()));exception when others then if sqlerrm='denied' then blocked:=true;else raise;end if;end;
if not blocked then raise exception 'auth';end if;
perform public.nohut_reservation_v1(jsonb_build_object('action','confirmed','actor',a,'reference','test','id',(select id from nohut_private.reservation_inbox where token_hash=repeat('a',64))));
blocked:=false;
begin perform public.nohut_reservation_v1(jsonb_build_object('action','confirmed','actor',a,'reference','test','id',(select id from nohut_private.reservation_inbox where token_hash=repeat('b',64))));exception when others then if sqlerrm='conflict' then blocked:=true;else raise;end if;end;
if not blocked then raise exception 'overlap';end if;
if public.nohut_reservation_v1(q||'{"action":"status"}') ->>'state'<>'confirmed' then raise exception 'status';end if;
end $$;
select 'passed' as checks;
rollback;