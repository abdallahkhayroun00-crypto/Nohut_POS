-- The scheduler names the restaurant itself; no NOHUT_TRENDYOL_RESTAURANT_ID
-- secret is needed. The Trendyol secrets belong to one restaurant, so nothing
-- runs if a second one ever appears.
do $do$
begin
  if to_regprocedure('nohut_private.trendyol_live_tick()') is not null then
    execute $fn$
      create or replace function nohut_private.trendyol_live_tick() returns void
      language sql security definer set search_path = '' as $body$
        select net.http_post(
          url := 'https://bccwdutmrkptupiwbnwf.supabase.co/functions/v1/trendyol-live',
          headers := jsonb_build_object('Content-Type', 'application/json',
            'x-nohut-key', (select key from nohut_private.trendyol_live_key)),
          body := jsonb_build_object('restaurant', r.restaurant_id), timeout_milliseconds := 25000)
        from nohut_private.restaurants r
        where (select count(*) from nohut_private.restaurants) = 1;
      $body$
    $fn$;
  end if;
end $do$;
