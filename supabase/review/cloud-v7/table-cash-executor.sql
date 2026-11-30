-- REVIEW ONLY. Disposable PostgreSQL; not a production migration.
-- No public RPC, no user-facing grants, no existing POS tables modified.
create schema nohut_v7_review;
revoke all on schema nohut_v7_review from public, anon, authenticated;
set search_path = nohut_v7_review, pg_catalog;
create table tenant (id uuid primary key);
create table actor (tenant_id uuid references tenant, id uuid, active boolean not null default true,
  grants text[] not null, primary key(tenant_id,id));
create table product (tenant_id uuid references tenant, id uuid, price bigint not null check(price between 0 and 100000000),
  active boolean not null default true, primary key(tenant_id,id));
create table orders (tenant_id uuid references tenant, id uuid, table_no integer not null check(table_no between 1 and 5),
  business_day date not null, daily_number bigint not null, version bigint not null check(version > 0),
  total bigint not null check(total between 0 and 1000000000000), paid bigint not null default 0 check(paid >= 0 and paid <= total),
  closed boolean not null default false, primary key(tenant_id,id), unique(tenant_id,business_day,daily_number),
  check(not closed or paid=total));
create unique index one_open_table on orders(tenant_id,table_no) where not closed;
create table line (tenant_id uuid, order_id uuid, request_id uuid, product_id uuid,
  qty integer not null check(qty between 1 and 1000), unit_price bigint not null check(unit_price >= 0),
  primary key(tenant_id,request_id,product_id), foreign key(tenant_id,order_id) references orders,
  foreign key(tenant_id,product_id) references product);
create table cash_payment (tenant_id uuid, request_id uuid, order_id uuid, actor_id uuid,
  amount bigint not null check(amount > 0), received bigint not null check(received >= amount),
  primary key(tenant_id,request_id), foreign key(tenant_id,order_id) references orders,
  foreign key(tenant_id,actor_id) references actor);
create table receipt (tenant_id uuid, request_id uuid, actor_id uuid, operation text not null,
  payload jsonb not null, result jsonb not null, created_at timestamptz not null default now(),
  primary key(tenant_id,request_id), foreign key(tenant_id,actor_id) references actor);
-- This is an internal reference implementation. The actor comes from a
-- future verified session adapter; callers must not be granted EXECUTE.
create function execute_command(t uuid, a uuid, req uuid, op text, p jsonb)
returns jsonb language plpgsql security invoker set search_path = nohut_v7_review, pg_catalog as $$
declare
  permission text; grants text[]; old receipt%rowtype; o orders%rowtype;
  oid uuid; pid uuid; tab integer; expected bigint; q integer; price bigint;
  amount bigint; received bigint; result jsonb; day date;
  next_number bigint; keys text[]; allowed text[];
begin
  if t is null or a is null or req is null or jsonb_typeof(p) is distinct from 'object'
     or octet_length(p::text)>4096 then raise exception 'invalid_request' using errcode='22023'; end if;
  permission := case op when 'open_table' then 'orders.create' when 'add_line' then 'orders.edit'
    when 'move_table' then 'orders.move' when 'cash_payment' then 'payments.take'
    when 'close_table' then 'orders.release' else null end;
  if permission is null then raise exception 'unsupported_operation' using errcode='22023'; end if;
  -- Coarse tenant lock first: serialize this experimental slice. No PC lease,
  -- no external I/O. Finer-grained locks need proof before optimization.
  perform 1 from tenant where id=t for update;
  if not found then raise exception 'forbidden' using errcode='42501'; end if;
  select x.grants into grants from actor x where x.tenant_id=t and x.id=a and x.active for share;
  if not found or not (permission=any(grants)) then raise exception 'forbidden' using errcode='42501'; end if;
  select * into old from receipt r where r.tenant_id=t and r.request_id=req;
  if found then
    if old.actor_id<>a or old.operation<>op or old.payload<>p then raise exception 'request_conflict' using errcode='23505'; end if;
    return old.result;
  end if;
  allowed:=case op when 'open_table' then array['order_id','table_no','product_id','qty']
    when 'add_line' then array['order_id','expected_version','product_id','qty']
    when 'move_table' then array['order_id','expected_version','table_no']
    when 'cash_payment' then array['order_id','expected_version','amount','received']
    when 'close_table' then array['order_id','expected_version'] end;
  select array_agg(k order by k) into keys from jsonb_object_keys(p) k;
  if cardinality(keys) is distinct from cardinality(allowed) or not (keys <@ allowed) then
    raise exception 'invalid_fields' using errcode='22023'; end if;
  if jsonb_typeof(p->'order_id') is distinct from 'string' then raise exception 'invalid_order'; end if;
  oid:=(p->>'order_id')::uuid;
  if op<>'open_table' then
    if jsonb_typeof(p->'expected_version') is distinct from 'number' or (p->>'expected_version') !~ '^[1-9][0-9]*$' then raise exception 'invalid_version'; end if;
    expected:=(p->>'expected_version')::bigint;
    select * into o from orders where tenant_id=t and id=oid for update;
    if not found then raise exception 'unknown_order' using errcode='22023'; end if;
    if o.version<>expected then raise exception 'stale_version' using errcode='40001'; end if;
    if o.closed then raise exception 'closed_order' using errcode='22023'; end if;
  end if;
  if op in ('open_table','move_table') then
    if jsonb_typeof(p->'table_no') is distinct from 'number' or (p->>'table_no') !~ '^[1-5]$' then raise exception 'invalid_table'; end if;
    tab:=(p->>'table_no')::int;
  end if;
  if op in ('open_table','add_line') then
    if jsonb_typeof(p->'product_id') is distinct from 'string' or jsonb_typeof(p->'qty') is distinct from 'number'
      or (p->>'qty') !~ '^[1-9][0-9]{0,3}$' then raise exception 'invalid_line'; end if;
    pid:=(p->>'product_id')::uuid; q:=(p->>'qty')::int;
    if q>1000 then raise exception 'invalid_qty'; end if;
    select x.price into price from product x where x.tenant_id=t and x.id=pid and x.active for share;
    if not found then raise exception 'unavailable_product' using errcode='22023'; end if;
  end if;
  case op
    when 'open_table' then
      day:=(now() at time zone 'Europe/Istanbul')::date;
      select coalesce(max(daily_number),0)+1 into next_number from orders where tenant_id=t and business_day=day;
      insert into orders(tenant_id,id,table_no,business_day,daily_number,version,total) values(t,oid,tab,day,next_number,1,price*q);
      insert into line values(t,oid,req,pid,q,price);
    when 'add_line' then
      insert into line values(t,oid,req,pid,q,price);
      update orders set total=total+price*q,version=version+1 where tenant_id=t and id=oid;
    when 'move_table' then
      update orders set table_no=tab,version=version+1 where tenant_id=t and id=oid;
    when 'cash_payment' then
      if jsonb_typeof(p->'amount') is distinct from 'number' or jsonb_typeof(p->'received') is distinct from 'number'
        or (p->>'amount') !~ '^[1-9][0-9]{0,12}$' or (p->>'received') !~ '^[1-9][0-9]{0,12}$' then raise exception 'invalid_cash'; end if;
      amount:=(p->>'amount')::bigint; received:=(p->>'received')::bigint;
      if amount>o.total-o.paid or received<amount then raise exception 'invalid_cash' using errcode='22023'; end if;
      insert into cash_payment values(t,req,oid,a,amount,received);
      update orders set paid=paid+amount,version=version+1 where tenant_id=t and id=oid;
    when 'close_table' then
      if o.paid<>o.total then raise exception 'outstanding_balance' using errcode='22023'; end if;
      update orders set closed=true,version=version+1 where tenant_id=t and id=oid;
  end case;
  select * into strict o from orders where tenant_id=t and id=oid;
  result:=jsonb_build_object('status','confirmed','order_id',o.id,'version',o.version,'table_no',o.table_no,
      'total_kurus',o.total,'paid_kurus',o.paid,'due_kurus',o.total-o.paid,'closed',o.closed,'daily_number',o.daily_number);
  insert into receipt(tenant_id,request_id,actor_id,operation,payload,result) values(t,req,a,op,p,result);
  return result;
end $$;
revoke all on all tables in schema nohut_v7_review from public, anon, authenticated;
revoke all on all functions in schema nohut_v7_review from public, anon, authenticated;
reset search_path;
