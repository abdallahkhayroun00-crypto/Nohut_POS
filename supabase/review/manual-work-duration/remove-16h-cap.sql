-- REVIEW ONLY: not an applied migration. Run in disposable PostgreSQL first.
-- Owner removed the arbitrary 16-hour limit, not date/interval/break checks.
begin;
-- Existing manual attendance has a separate named 16-hour constraint.
alter table nohut_private.shifts drop constraint manual_shift_span;
alter table nohut_private.shifts add constraint manual_shift_span
  check(source<>'manual' or (ended_at is not null and ended_at>started_at
    and break_minutes<extract(epoch from ended_at-started_at)/60));
do $$
declare constraint_name text; matches integer;
begin
  select count(*), min(conname::text) into matches, constraint_name
  from pg_constraint
  where conrelid = 'nohut_private.shift_plans'::regclass and contype = 'c'
    and pg_get_constraintdef(oid) like '%960%'
    and pg_get_constraintdef(oid) like '%ends_next_day%'
    and pg_get_constraintdef(oid) like '%break_minutes%';
  if matches <> 1 then raise exception 'Expected exactly one legacy shift interval check'; end if;
  execute format('alter table nohut_private.shift_plans drop constraint %I', constraint_name);
end $$;
alter table nohut_private.shift_plans add constraint shift_plans_valid_manual_interval
  check((day_off and start_minute=0 and end_minute=0 and not ends_next_day and break_minutes=0)
    or (not day_off and ends_next_day=(end_minute<=start_minute)
      and end_minute-start_minute+case when ends_next_day then 1440 else 0 end > 0
      and break_minutes<end_minute-start_minute+case when ends_next_day then 1440 else 0 end));

create or replace function nohut_private.plan_facts(p jsonb) returns jsonb
language plpgsql immutable set search_path='' as $$
declare a integer; b integer; span integer; d date;
begin
  perform nohut_private.command_shape(p,'{"date":"string","start":"string","end":"string","endsNextDay":"boolean","dayOff":"boolean","breakMinutes":"integer","note":"string"}');
  if p->>'date' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or p->>'start' !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
    or p->>'end' !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or length(p->>'note')>200 then
    raise exception 'invalid planned shift values' using errcode='22023'; end if;
  d:=(p->>'date')::date;
  a:=split_part(p->>'start',':',1)::integer*60+split_part(p->>'start',':',2)::integer;
  b:=split_part(p->>'end',':',1)::integer*60+split_part(p->>'end',':',2)::integer;
  span:=b-a+case when (p->>'endsNextDay')::boolean then 1440 else 0 end;
  if (p->>'dayOff')::boolean then
    if a<>0 or b<>0 or (p->>'endsNextDay')::boolean or (p->>'breakMinutes')::integer<>0 then raise exception 'invalid day off' using errcode='22023'; end if;
  elsif (p->>'endsNextDay')::boolean is distinct from (b<=a) or span <= 0
    or (p->>'breakMinutes')::integer not between 0 and 600 or (p->>'breakMinutes')::integer>=span then
    raise exception 'invalid planned interval' using errcode='22023';
  end if;
  return jsonb_build_object('planned_day',d,'start_minute',a,'end_minute',b,'ends_next_day',(p->>'endsNextDay')::boolean,
    'day_off',(p->>'dayOff')::boolean,'break_minutes',(p->>'breakMinutes')::integer,'note',p->>'note');
end $$;
commit;
