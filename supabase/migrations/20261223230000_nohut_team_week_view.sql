-- The team's week for the phones (owner 2026-12-23): Yönetici sees who works
-- now, today, tomorrow and the whole week; Personel see each other's plan and
-- hours. Read-only. Pay is only in a Yönetici's answer; notes are in nobody's.
--  * hours: live_shifts, so a Giriş/Çıkış written while the POS is off counts;
--  * plans: the POS's copy plus the plan writes that still wait, which the
--    phone lays over it (work_overlay.dart), as it does for the own week.
begin;

create function public.nohut_team_week_view(
  p_device_id uuid, p_client text, p_permission_version bigint, p_week_start date default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  boss boolean;
  today date := (now() at time zone 'Europe/Istanbul')::date;
  ws date;
  list jsonb;
begin
  boss := nohut_private.authorize(uid, sid, p_device_id, p_client, 'dashboard.view', p_permission_version) is not distinct from 'ok';
  if not boss and nohut_private.authorize(uid, sid, p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if not nohut_private.is_projection_snapshot_visible(u.restaurant_id) then
    raise exception 'initial_sync_not_active' using errcode = '55000';
  end if;
  ws := nohut_private.monday_of(coalesce(p_week_start, today));

  with emp as (
    select e.employee_id, e.display_name, e.pay_type, e.pay_rate_kurus, a.user_id, a.is_owner, i.local_id, f.photo_url
      from nohut_private.employees e
      join lateral (select min(x.local_id) as local_id from nohut_private.employee_source_ids x
                     where x.restaurant_id = e.restaurant_id and x.employee_id = e.employee_id) i on i.local_id is not null
      left join lateral (select x.user_id, x.is_owner from nohut_private.app_users x
                     where x.restaurant_id = e.restaurant_id and x.pos_employee_id = i.local_id and x.active
                     order by x.user_id limit 1) a on true
      left join nohut_private.staff_profiles f on f.user_id = a.user_id
     where e.restaurant_id = u.restaurant_id and e.active and e.deleted_at is null
  ), sh as (
    select s.employee_id, s.started_at, s.ended_at, s.break_minutes
      from nohut_private.live_shifts(u.restaurant_id) s
     where (s.started_at at time zone 'Europe/Istanbul')::date between ws and ws + 6
        -- Still at work from Sunday night.
        or (ws = nohut_private.monday_of(today) and s.ended_at is null and s.started_at > now() - interval '24 hours')
  ), pl as (
    select p.* from nohut_private.shift_plans p
     where p.restaurant_id = u.restaurant_id and not p.cancelled and p.planned_day between ws and ws + 6
  ), wr as (
    select c.envelope->>'actor_user_id' as actor, c.issued_at, jsonb_build_object('requestId', c.request_id,
             'issuedAt', c.issued_at, 'state', c.state, 'payload', (c.envelope->'payload') - 'note') as j
      from nohut_private.commands c
     where c.restaurant_id = u.restaurant_id and c.issued_at > now() - interval '7 days'
       and c.envelope->>'action_type' in ('plan_save', 'plan_cancel', 'plan_copy_week')
       and (c.state in ('pending', 'processing') and c.expires_at > now()
         or c.state = 'confirmed' and (c.issued_at > now() - interval '10 minutes'
              or nohut_private.not_uploaded(c.restaurant_id, c.authority_epoch, c.result)))
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', e.local_id, 'name', e.display_name, 'photoUrl', e.photo_url,
      'me', u.pos_employee_id is not null and e.local_id = u.pos_employee_id,
      'plans', coalesce((select jsonb_agg(jsonb_build_object('id', p.plan_id, 'updatedAt', p.local_updated_at,
          'date', to_char(p.planned_day, 'YYYY-MM-DD'),
          'start', lpad((p.start_minute / 60)::text, 2, '0') || ':' || lpad((p.start_minute % 60)::text, 2, '0'),
          'end', lpad((p.end_minute / 60)::text, 2, '0') || ':' || lpad((p.end_minute % 60)::text, 2, '0'),
          'endsNextDay', p.ends_next_day, 'dayOff', p.day_off, 'breakMinutes', p.break_minutes)
          order by p.planned_day, p.start_minute) from pl p where p.employee_id = e.employee_id), '[]'::jsonb),
      'work', coalesce((select jsonb_agg(jsonb_build_object('start', s.started_at, 'end', s.ended_at,
          'breakMinutes', s.break_minutes) order by s.started_at) from sh s where s.employee_id = e.employee_id), '[]'::jsonb),
      'writes', coalesce((select jsonb_agg(w.j order by w.issued_at) from wr w where w.actor = e.user_id::text), '[]'::jsonb))
      || case when boss then jsonb_build_object('payType', e.pay_type, 'rateCents', e.pay_rate_kurus) else '{}'::jsonb end
      order by e.display_name, e.local_id), '[]'::jsonb)
    into list
    from emp e
   -- The restaurant's owner is not on the rota unless hours were written.
   where not coalesce(e.is_owner, false)
      or exists (select 1 from sh where sh.employee_id = e.employee_id)
      or exists (select 1 from pl where pl.employee_id = e.employee_id);

  return jsonb_build_object('status', 'ok', 'today', to_char(today, 'YYYY-MM-DD'),
    'weekStart', to_char(ws, 'YYYY-MM-DD'), 'people', list);
end $$;
revoke all on function public.nohut_team_week_view(uuid, text, bigint, date) from public, anon, authenticated, service_role;
grant execute on function public.nohut_team_week_view(uuid, text, bigint, date) to authenticated;

commit;
