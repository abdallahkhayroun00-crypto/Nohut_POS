-- Yönetici Ana Sayfa / Personel in the cloud apps (owner 2026-12-21):
--  1. "Açık Hesaplar" listed only the selected day's open Masa / Gel-Al orders,
--     so older unpaid Gel-Al accounts were invisible. openAccounts now holds
--     every open Masa / Gel-Al order up to the selected day; orders, online and
--     all money totals stay limited to that day.
--  2. The overview had no 'team' key, so "Bugün ekip" always said 0. It now
--     carries the day's plans and Mesai (open shifts counted live until now),
--     plus the whole week per person: plans, Mesai, minutes and pay estimate
--     (Saatlik rate × minutes; the POS stays the authority for Maaş).
--
-- Read-only. No order, shift, payment or employee row is changed or deleted.
-- nohut_owner_overview is patched in place from its LIVE definition with
-- anchors that must match exactly once, so no newer change is lost.

create or replace function nohut_private.owner_team_week(p_rid uuid, p_day date)
returns jsonb
language sql
stable
set search_path to ''
as $fn$
  with bounds as (
    select (p_day - (extract(isodow from p_day)::int - 1))::date as ws
  ), days as (
    select (b.ws + g)::date as day from bounds b, generate_series(0, 6) g
  ), emp as (
    select e.employee_id, e.display_name, e.pay_type, e.pay_rate_kurus
      from nohut_private.employees e
     where e.restaurant_id = p_rid and e.deleted_at is null and e.active
  ), sh as (
    select s.employee_id,
           (s.started_at at time zone 'Europe/Istanbul')::date as day,
           to_char(s.started_at at time zone 'Europe/Istanbul', 'HH24:MI') as start_hm,
           case when s.ended_at is null then null
                else to_char(s.ended_at at time zone 'Europe/Istanbul', 'HH24:MI') end as end_hm,
           s.ended_at is null as open,
           greatest(0, (extract(epoch from (coalesce(s.ended_at, now()) - s.started_at)) / 60)::int
                       - coalesce(s.break_minutes, 0)) as minutes,
           s.started_at
      from nohut_private.shifts s, bounds b
     where s.restaurant_id = p_rid and not s.voided
       and s.started_at >= (b.ws::timestamp at time zone 'Europe/Istanbul')
       and s.started_at < ((b.ws + 7)::timestamp at time zone 'Europe/Istanbul')
       and s.started_at <= now()
  ), pl as (
    select p.employee_id, p.employee_label, p.planned_day as day, p.ends_next_day,
           to_char(make_time(p.start_minute / 60 % 24, p.start_minute % 60, 0), 'HH24:MI') as start_hm,
           to_char(make_time(p.end_minute / 60 % 24, p.end_minute % 60, 0), 'HH24:MI') as end_hm,
           greatest(0, (case when p.ends_next_day or p.end_minute < p.start_minute
                             then p.end_minute + 1440 else p.end_minute end)
                       - p.start_minute - coalesce(p.break_minutes, 0)) as minutes
      from nohut_private.shift_plans p, bounds b
     where p.restaurant_id = p_rid and not p.cancelled and not p.day_off
       and p.planned_day between b.ws and b.ws + 6
  ), people as (
    select e.employee_id, e.display_name,
           jsonb_build_object(
             'id', e.employee_id, 'name', e.display_name,
             'payType', e.pay_type, 'rateCents', e.pay_rate_kurus,
             'plannedMinutes', coalesce((select sum(minutes) from pl where pl.employee_id = e.employee_id), 0),
             'workedMinutes', coalesce((select sum(minutes) from sh where sh.employee_id = e.employee_id), 0),
             'open', exists (select 1 from sh where sh.employee_id = e.employee_id and sh.open),
             'earnedCents', case when e.pay_type = 'Saatlik' and e.pay_rate_kurus is not null
                                 then (coalesce((select sum(minutes) from sh where sh.employee_id = e.employee_id), 0)
                                       * e.pay_rate_kurus / 60)::bigint else null end,
             'days', (select coalesce(jsonb_object_agg(dd.day, jsonb_build_object(
                         'plans', coalesce((select jsonb_agg(jsonb_build_object('start', pl.start_hm, 'end', pl.end_hm,
                                     'endsNextDay', pl.ends_next_day, 'minutes', pl.minutes) order by pl.start_hm)
                                   from pl where pl.employee_id = e.employee_id and pl.day = dd.day), '[]'::jsonb),
                         'shifts', coalesce((select jsonb_agg(jsonb_build_object('start', sh.start_hm, 'end', sh.end_hm,
                                     'open', sh.open, 'minutes', sh.minutes) order by sh.started_at)
                                   from sh where sh.employee_id = e.employee_id and sh.day = dd.day), '[]'::jsonb))),
                       '{}'::jsonb) from days dd)) as j
      from emp e
     where exists (select 1 from sh where sh.employee_id = e.employee_id)
        or exists (select 1 from pl where pl.employee_id = e.employee_id)
  )
  select jsonb_build_object(
    'planned', coalesce((select jsonb_agg(jsonb_build_object(
                  'employeeName', coalesce(em.display_name, pl.employee_label),
                  'start', pl.start_hm, 'end', pl.end_hm, 'endsNextDay', pl.ends_next_day)
                  order by pl.start_hm)
                from pl left join emp em on em.employee_id = pl.employee_id
               where pl.day = p_day), '[]'::jsonb),
    'worked', coalesce((select jsonb_agg(jsonb_build_object('name', x.name, 'minutes', x.minutes, 'open', x.open)
                  order by x.name)
                from (select coalesce(em.display_name, '') as name, sum(sh.minutes)::int as minutes, bool_or(sh.open) as open
                        from sh left join emp em on em.employee_id = sh.employee_id
                       where sh.day = p_day group by 1) x), '[]'::jsonb),
    'actualMinutes', coalesce((select sum(minutes) from sh where sh.day = p_day), 0),
    'week', jsonb_build_object(
      'start', (select ws from bounds),
      'end', (select ws + 6 from bounds),
      'people', coalesce((select jsonb_agg(j order by display_name) from people), '[]'::jsonb)));
$fn$;

revoke all on function nohut_private.owner_team_week(uuid, date) from public, anon, authenticated;

do $mig$
declare
  def text;
  n int;
  patch record;
begin
  for patch in
    select * from (values
      (E'where o.restaurant_id = rid and o.deleted_at is null and o.business_day = d\n  ), shaped as (',
       E'where o.restaurant_id = rid and o.deleted_at is null\n       and (o.business_day = d\n            or (o.business_day < d and not o.cancelled and o.closed_at is null and o.status <> ''closed''\n                and not o.table_released and o.channel in (''masa'', ''gel_al'')))\n  ), shaped as ('),
      ('select o.order_id, o.opened_at, o.channel, o.closed_at, o.cancelled, o.status, o.table_released,',
       'select o.order_id, o.opened_at, o.channel, o.closed_at, o.cancelled, o.status, o.table_released, o.business_day,'),
      ('coalesce(jsonb_agg(j order by opened_at) filter (where not cancelled), ''[]''::jsonb)',
       'coalesce(jsonb_agg(j order by opened_at) filter (where not cancelled and business_day = d), ''[]''::jsonb)'),
      ('filter (where not cancelled and channel in (''trendyol'', ''yemeksepeti'', ''migros''))',
       'filter (where not cancelled and business_day = d and channel in (''trendyol'', ''yemeksepeti'', ''migros''))'),
      ('''staff'', ''[]''::jsonb,',
       '''staff'', ''[]''::jsonb, ''team'', nohut_private.owner_team_week(rid, d),')
    ) v(anchor, replacement)
  loop
    def := pg_get_functiondef('public.nohut_owner_overview(uuid,text,date)'::regprocedure);
    n := (length(def) - length(replace(def, patch.anchor, ''))) / length(patch.anchor);
    if n <> 1 then
      raise exception 'anchor found % times: %', n, patch.anchor;
    end if;
    execute replace(def, patch.anchor, patch.replacement);
  end loop;
end
$mig$;

revoke all on function public.nohut_owner_overview(uuid, text, date) from public, anon;
grant execute on function public.nohut_owner_overview(uuid, text, date) to authenticated;
