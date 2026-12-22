-- New Trendyol orders reach the phones sooner: read every 15 seconds instead
-- of 30, and alert also when the order was already accepted at the first read
-- (orders are accepted automatically). Nothing is deleted or rewritten.
do $do$
declare
  def text := pg_get_functiondef('public.nohut_trendyol_live_store(uuid,jsonb,jsonb,text)'::regprocedure);
  old constant text := $q$where o->>'status' = 'Created' and$q$;
begin
  if position(old in def) = 0 then raise exception 'nohut_trendyol_live_store changed; review this migration'; end if;
  execute replace(def, old, $q$where o->>'status' in ('Created', 'Picking', 'Invoiced') and$q$);
  -- Plain Postgres (CI) has no pg_cron. The same name updates the schedule.
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('nohut-trendyol-live', '15 seconds', 'select nohut_private.trendyol_live_tick()');
  end if;
end $do$;
