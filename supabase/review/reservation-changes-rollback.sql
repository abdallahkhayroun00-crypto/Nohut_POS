begin;
do $$
declare x jsonb; q jsonb; y jsonb; owner_id uuid; rid uuid; t text;
begin
select user_id into strict owner_id from nohut_private.app_users where is_owner and active;
t:=to_char((select d from generate_series(current_date+55,current_date+58,'1 day') d where extract(isodow from d)<>1 limit 1),'YYYY-MM-DD')||'T17:00';
x:=public.nohut_reservation_v2(jsonb_build_object('action','create','slot',t,'hash',repeat('e',64),'name','Synthetic Guest','phone','+900000000000','party',2,'tables',array[1],'join',false,'food','[]'::jsonb));
select id into strict rid from nohut_private.reservation_inbox where token_hash=repeat('e',64);
q:=jsonb_build_object('action','lookup','ref',x->>'reference','phone','+900000000000','source','synthetic');
if public.nohut_reservation_v2(q||'{"phone":"+900000000001"}')->>'error'<>'lookup' then raise exception 'privacy';end if;
perform public.nohut_reservation_v2(jsonb_build_object('action','confirmed','actor',owner_id,'id',rid,'reference','TEST'));
y:=public.nohut_reservation_v2(q||jsonb_build_object('action','edit','slot',t,'revision',0,'party',4,'tables',array[3],'join',false,'food','[{"name":"Falafel Dürüm","qty":2}]'::jsonb));
if y->>'party'<>'2' or y->'proposal'->>'party'<>'4' then raise exception 'pending';end if;
perform public.nohut_reservation_v2(jsonb_build_object('action','accept','actor',owner_id,'id',rid,'revision',1));
y:=public.nohut_reservation_v2(q||'{"action":"cancel","revision":2}');
if y->>'state'<>'confirmed' or y->>'party'<>'4' or y->'food'->0->>'qty'<>'2' then raise exception 'edit';end if;
perform public.nohut_reservation_v2(jsonb_build_object('action','reject','actor',owner_id,'id',rid,'revision',3));
y:=public.nohut_reservation_v2(q||'{"action":"cancel","revision":4}');
if y->>'state'<>'confirmed' then raise exception 'reject';end if;
perform public.nohut_reservation_v2(jsonb_build_object('action','accept','actor',owner_id,'id',rid,'revision',5));
if public.nohut_reservation_v2(q)->>'state'<>'cancelled' then raise exception 'cancel';end if;
end $$;
select 'passed' as checks;
rollback;