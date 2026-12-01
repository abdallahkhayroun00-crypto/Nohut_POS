-- Synthetic records only. No network, Windows process, or provider call.
set search_path=nohut_v7_review,pg_catalog;
insert into tenant values ('10000000-0000-4000-8000-000000000001'),('10000000-0000-4000-8000-000000000002');
insert into actor values
 ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001',true,array['orders.create','orders.edit','orders.move','orders.release','payments.take']),
 ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000002',true,array['orders.create','orders.edit','orders.move','orders.release','payments.take']),
 ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000003',true,array['orders.create']),
 ('10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000004',true,array['orders.create']);
insert into product values ('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',15000,true);
do $$
declare
 t uuid:='10000000-0000-4000-8000-000000000001';
 a uuid:='20000000-0000-4000-8000-000000000001';
 b uuid:='20000000-0000-4000-8000-000000000002';
 o uuid:='40000000-0000-4000-8000-000000000001';
 product_id uuid:='30000000-0000-4000-8000-000000000001';
 r uuid:='50000000-0000-4000-8000-000000000001';
 p jsonb; first jsonb; ans jsonb;
begin
 if has_function_privilege('authenticated','nohut_v7_review.execute_command(uuid,uuid,uuid,text,jsonb)','execute') or
    has_function_privilege('anon','nohut_v7_review.execute_command(uuid,uuid,uuid,text,jsonb)','execute') then
   raise exception 'unexpected public access';
 end if;
 p:=jsonb_build_object('order_id',o,'table_no',1,'product_id',product_id,'qty',2);
 first:=execute_command(t,a,r,'open_table',p);
 if first->>'total_kurus'<>'30000' or first->>'version'<>'1' then raise exception 'open failed'; end if;
 if execute_command(t,a,r,'open_table',p)<>first then raise exception 'idempotent response mismatch'; end if;
 begin perform execute_command(t,a,r,'open_table',p||'{"qty":3}'); raise exception 'expected conflict'; exception when unique_violation then null; end;
 begin perform execute_command(t,b,r,'open_table',p); raise exception 'expected actor conflict'; exception when unique_violation then null; end;
 begin perform execute_command(t,b,gen_random_uuid(),'open_table',p||jsonb_build_object('order_id',gen_random_uuid())); raise exception 'expected occupied table'; exception when unique_violation then null; end;
 begin perform execute_command(t,b,gen_random_uuid(),'open_table',p||'{"price":1}'); raise exception 'expected invalid fields'; exception when invalid_parameter_value then null; end;
 begin perform execute_command('10000000-0000-4000-8000-000000000002',a,gen_random_uuid(),'open_table',p); raise exception 'expected tenant denial'; exception when insufficient_privilege then null; end;
 p:=jsonb_build_object('order_id',o,'expected_version',1,'amount',10000,'received',12000);
 begin perform execute_command(t,'20000000-0000-4000-8000-000000000003',gen_random_uuid(),'cash_payment',p); raise exception 'expected permission denial'; exception when insufficient_privilege then null; end;
 r:=gen_random_uuid(); ans:=execute_command(t,b,r,'cash_payment',p);
 if ans->>'due_kurus'<>'20000' or ans->>'version'<>'2' then raise exception 'partial payment failed'; end if;
 if execute_command(t,b,r,'cash_payment',p)<>ans then raise exception 'lost ACK retry changed receipt'; end if;
 begin perform execute_command(t,a,gen_random_uuid(),'cash_payment',p); raise exception 'expected stale version'; exception when serialization_failure then null; end;
 begin perform execute_command(t,a,gen_random_uuid(),'cash_payment',p||'{"expected_version":2,"amount":25000,"received":25000}'); raise exception 'expected overpayment denial'; exception when invalid_parameter_value then null; end;
 begin perform execute_command(t,a,gen_random_uuid(),'close_table',jsonb_build_object('order_id',o,'expected_version',2)); raise exception 'expected outstanding balance denial'; exception when invalid_parameter_value then null; end;
 ans:=execute_command(t,a,gen_random_uuid(),'add_line',jsonb_build_object('order_id',o,'expected_version',2,'product_id',product_id,'qty',1));
 if ans->>'total_kurus'<>'45000' or ans->>'due_kurus'<>'35000' then raise exception 'add line failed'; end if;
 ans:=execute_command(t,b,gen_random_uuid(),'move_table',jsonb_build_object('order_id',o,'expected_version',3,'table_no',2));
 if ans->>'table_no'<>'2' then raise exception 'move failed'; end if;
 ans:=execute_command(t,a,gen_random_uuid(),'cash_payment',p||'{"expected_version":4,"amount":35000,"received":35000}');
 if ans->>'due_kurus'<>'0' then raise exception 'full payment failed'; end if;
 ans:=execute_command(t,b,gen_random_uuid(),'close_table',jsonb_build_object('order_id',o,'expected_version',5));
 if ans->>'closed'<>'true' then raise exception 'close failed'; end if;
 if (select count(*) from cash_payment where order_id=o)<>2 or
    (select sum(amount) from cash_payment where order_id=o)<>45000 or
    (select count(*) from receipt where tenant_id=t)<>6 then raise exception 'receipt/ledger mismatch'; end if;
end $$;
reset search_path;
