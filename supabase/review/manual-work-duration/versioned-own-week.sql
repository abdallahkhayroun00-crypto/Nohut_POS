-- REVIEW ONLY: preserve existing authorization and privileges.
-- Version stamps retain PostgreSQL microsecond precision; absent legacy stamps remain null.
begin;
create or replace function public.nohut_workforce_own_week(
  p_device_id uuid,
  p_client text,
  p_permission_version bigint,
  p_week_start date default null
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
    'breakMinutes', sh.break_minutes,
    'note', sh.note,
    'source', sh.source,
    'voided', sh.voided
  ) order by sh.started_at), '[]'::jsonb)
  into work_json
  from nohut_private.shifts sh
  where sh.restaurant_id = u.restaurant_id and sh.employee_id = eid
    and (sh.started_at at time zone 'Europe/Istanbul')::date between ws and we
    and not sh.voided;

  can_pay := nohut_private.authorize(auth.uid(), public.nohut_jwt_claim('session_id')::uuid,
      p_device_id, p_client, 'payroll.self.view', p_permission_version) = 'ok';

  if s.employee_id is not null then
    status_json := jsonb_build_object(
      'status', s.submission_status,
      'minutes', s.worked_minutes,
      'submittedAt', s.submitted_at
    );
    if can_pay and s.payroll_eligible then
      pay_json := jsonb_build_object(
        'payrollEligible', true,
        'minutes', s.worked_minutes,
        'earnedCents', s.earned_kurus,
        'paidCents', s.paid_kurus,
        'advanceCents', s.advance_kurus,
        'remainingCents', s.remaining_kurus,
        'financialStatus', s.financial_status,
        'reviewStatus', s.review_status,
        'overdue', s.overdue,
        'lastPaidOn', case when s.last_paid_on is null then null else to_char(s.last_paid_on, 'YYYY-MM-DD') end,
        'rate', case when s.pay_type is null then null else jsonb_build_object('payType', s.pay_type, 'rateCents', s.rate_kurus) end
      );
    else
      pay_json := jsonb_build_object('payrollEligible', false);
    end if;
    fresh := nohut_private.sync_freshness(u.restaurant_id, s.source_revision, s.calculated_at);
  else
    status_json := jsonb_build_object('status', 'Taslak', 'minutes', 0, 'submittedAt', null);
    pay_json := case when can_pay and coalesce(emp.payroll_eligible, true)
      then jsonb_build_object('payrollEligible', true, 'earnedCents', null, 'remainingCents', null, 'financialStatus', 'Çalışma kaydı yok')
      else jsonb_build_object('payrollEligible', false) end;
    fresh := nohut_private.sync_freshness(u.restaurant_id, null, null);
  end if;

  return jsonb_build_object(
    'today', to_char(today_day, 'YYYY-MM-DD'),
    'weekStart', to_char(ws, 'YYYY-MM-DD'),
    'syncMeta', fresh,
    'week', jsonb_build_object(
      'employee', jsonb_build_object(
        'id', u.pos_employee_id,
        'name', emp.display_name,
        'payrollEligible', coalesce(emp.payroll_eligible, true),
        'payType', case when can_pay and coalesce(emp.payroll_eligible, true) then emp.pay_type else null end,
        'payRateCents', case when can_pay and coalesce(emp.payroll_eligible, true) then emp.pay_rate_kurus else null end
      ),
      'status', status_json,
      'plannedMinutes', coalesce(s.planned_minutes, 0),
      'plans', plans_json,
      'work', work_json,
      'pay', pay_json
    )
  );
end $$;

commit;
