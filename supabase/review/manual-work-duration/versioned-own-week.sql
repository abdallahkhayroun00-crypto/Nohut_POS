-- REVIEW ONLY: preserve RE-07/RE-07B visibility gate and existing public response contract.
-- Add exact edit stamps and Istanbul business date without changing existing payroll fields.
begin;
create or replace function public.nohut_workforce_own_week(
  p_device_id uuid, p_client text, p_permission_version bigint, p_week_start date default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  u nohut_private.app_users;
  eid uuid;
  emp nohut_private.employees;
  today_day date := (clock_timestamp() at time zone 'Europe/Istanbul')::date;
  ws date;
  we date;
  s nohut_private.weekly_workforce_summaries;
  can_pay boolean;
  plans_json jsonb;
  work_json jsonb;
  pay_json jsonb;
  status_json jsonb;
  fresh jsonb;
begin
  if nohut_private.authorize(auth.uid(), public.nohut_jwt_claim('session_id')::uuid,
      p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = auth.uid();
  if not found then raise exception 'forbidden' using errcode = '42501'; end if;
  if not nohut_private.is_projection_snapshot_visible(u.restaurant_id) then
    raise exception 'initial_sync_not_active' using errcode = '55000';
  end if;
  if not found or u.pos_employee_id is null then
    raise exception 'actor not linked' using errcode = '42501';
  end if;
  select employee_id into eid from nohut_private.employee_source_ids
    where restaurant_id = u.restaurant_id and local_id = u.pos_employee_id;
  if not found then
    raise exception 'actor not linked' using errcode = '42501';
  end if;
  select * into emp from nohut_private.employees
    where restaurant_id = u.restaurant_id and employee_id = eid;

  ws := nohut_private.monday_of(coalesce(p_week_start, today_day));
  we := ws + 6;

  select * into s from nohut_private.weekly_workforce_summaries
    where restaurant_id = u.restaurant_id and employee_id = eid and week_start = ws;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', p.plan_id,
    'updatedAt', p.local_updated_at,
    'date', to_char(p.planned_day, 'YYYY-MM-DD'),
    'start', lpad((p.start_minute / 60)::text, 2, '0') || ':' || lpad((p.start_minute % 60)::text, 2, '0'),
    'end', lpad((p.end_minute / 60)::text, 2, '0') || ':' || lpad((p.end_minute % 60)::text, 2, '0'),
    'endsNextDay', p.ends_next_day,
    'dayOff', p.day_off,
    'breakMinutes', p.break_minutes,
    'note', p.note,
    'cancelled', p.cancelled
  ) order by p.planned_day, p.start_minute), '[]'::jsonb)
  into plans_json
  from nohut_private.shift_plans p
  where p.restaurant_id = u.restaurant_id and p.employee_id = eid
    and p.planned_day between ws and we and not p.cancelled;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', sh.shift_id,
    'updatedAt', sh.local_updated_at,
    'start', sh.started_at,
    'end', sh.ended_at,
    'source', sh.source,
    'breakMinutes', sh.break_minutes,
    'note', sh.note,
    'voided', sh.voided
  ) order by sh.started_at), '[]'::jsonb)
  into work_json
  from nohut_private.shifts sh
  where sh.restaurant_id = u.restaurant_id and sh.employee_id = eid
    and not sh.voided
    and (sh.started_at at time zone 'Europe/Istanbul')::date between ws and we;

  can_pay := nohut_private.authorize(auth.uid(), public.nohut_jwt_claim('session_id')::uuid,
    p_device_id, p_client, 'payroll.self.view', p_permission_version) = 'ok';

  if can_pay and s.employee_id is not null then
    pay_json := jsonb_build_object(
      'payrollEligible', s.payroll_eligible,
      'payType', s.pay_type,
      'rateCents', s.rate_kurus,
      'earnedCents', s.earned_kurus,
      'paidCents', s.paid_kurus,
      'advanceCents', s.advance_kurus,
      'overpaidCents', s.overpaid_kurus,
      'remainingCents', s.remaining_kurus,
      'missingRateMinutes', s.missing_rate_minutes,
      'rateComplete', s.rate_complete,
      'financialStatus', s.financial_status,
      'reviewStatus', s.review_status,
      'dueDate', to_char(s.due_date, 'YYYY-MM-DD'),
      'overdue', s.overdue,
      'lastPaidOn', case when s.last_paid_on is null then null else to_char(s.last_paid_on, 'YYYY-MM-DD') end
    );
  else
    pay_json := null;
  end if;

  status_json := jsonb_build_object(
    'submission', coalesce(s.submission_status, 'Taslak'),
    'submittedAt', s.submitted_at,
    'workedMinutes', coalesce(s.worked_minutes, 0),
    'plannedMinutes', coalesce(s.planned_minutes, 0)
  );

  fresh := nohut_private.projection_freshness(u.restaurant_id, 'workforce_summaries', s.source_revision, s.calculated_at);

  return jsonb_build_object(
    'today', to_char(today_day, 'YYYY-MM-DD'),
    'employee', jsonb_build_object(
      'id', u.pos_employee_id,
      'name', emp.display_name,
      'active', emp.active
    ),
    'week', jsonb_build_object(
      'weekStart', to_char(ws, 'YYYY-MM-DD'),
      'weekEnd', to_char(we, 'YYYY-MM-DD'),
      'plans', plans_json,
      'work', work_json,
      'status', status_json,
      'pay', pay_json
    ),
    'syncMeta', fresh
  );
end $$;

commit;
