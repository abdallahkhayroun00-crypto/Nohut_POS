-- RE-07 Canonical Visibility Fix (requested by Codex in PR #58 / #46 comment 7254562333):
-- Preserves chunked-promotion scale performance (QA-31/QA-31B) while guaranteeing atomic
-- client visibility: authenticated app reads NEVER see an unactivated snapshot while
-- chunked promotion is in progress (status='verifying') or before verified activation.
begin;

create or replace function nohut_private.is_projection_snapshot_visible(p_restaurant uuid)
returns boolean language sql stable security invoker set search_path = '' as $$
  -- Refuse visibility whenever:
  --   (a) any unactivated chunked promotion has cleared/written live projections (status != 'active'), OR
  --   (b) sync_migrations rows exist for this restaurant, yet NONE has ever been activated.
  -- Preserves stale-epoch readback (epoch_mismatch + preliminary=true) after an already-active
  -- migration rotates epochs before a subsequent resync starts promoting.
  select not exists (
    select 1
      from nohut_private.sync_migrations m
     where m.restaurant_id = p_restaurant
       and m.projections_cleared_at is not null
       and m.status in ('uploading', 'catching_up', 'verifying', 'verified_pending_activation')
  )
  and (
    not exists (select 1 from nohut_private.sync_migrations m where m.restaurant_id = p_restaurant)
    or exists (
      select 1
        from nohut_private.sync_migrations m
       where m.restaurant_id = p_restaurant
         and m.status = 'active'
    )
  );
$$;

create or replace function public.nohut_qr_menu_view(
  p_device_id uuid, p_client text, p_permission_version bigint
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := public.nohut_jwt_claim('session_id')::uuid;
  u nohut_private.app_users;
  q nohut_private.qr_menu_state;
  can_map jsonb;
  fresh jsonb;
  out_obj jsonb;
begin
  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'menu.view', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if not found then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  can_map := jsonb_build_object(
    'menu.product.edit', nohut_private.authorize(uid, sid, p_device_id, p_client, 'menu.product.edit', p_permission_version) = 'ok',
    'menu.price.edit', nohut_private.authorize(uid, sid, p_device_id, p_client, 'menu.price.edit', p_permission_version) = 'ok',
    'menu.category.edit', nohut_private.authorize(uid, sid, p_device_id, p_client, 'menu.category.edit', p_permission_version) = 'ok',
    'menu.campaign.edit', nohut_private.authorize(uid, sid, p_device_id, p_client, 'menu.campaign.edit', p_permission_version) = 'ok',
    'menu.stock.toggle', nohut_private.authorize(uid, sid, p_device_id, p_client, 'menu.stock.toggle', p_permission_version) = 'ok',
    'menu.qr.publish', nohut_private.authorize(uid, sid, p_device_id, p_client, 'menu.qr.publish', p_permission_version) = 'ok'
  );

  select * into q from nohut_private.qr_menu_state where restaurant_id = u.restaurant_id;
  if not nohut_private.is_projection_snapshot_visible(u.restaurant_id) then
    return jsonb_build_object(
      'available', false,
      'can', can_map,
      'message', 'İlk senkronizasyon henüz tamamlanmadı.',
      'syncMeta', jsonb_build_object('syncedAt', null, 'stale', true, 'reason', 'initial_sync_not_active')
    );
  end if;
  fresh := nohut_private.projection_freshness(u.restaurant_id, 'qr_menu_state', q.source_revision, q.calculated_at);

  if not found or not q.available then
    return jsonb_build_object(
      'available', false,
      'can', can_map,
      'message', 'Menü henüz Windows’ta yüklenmedi. Windows › QR Menü Yönetimi sayfasını açıp GitHub’a bağlanınca burada görünür.',
      'syncMeta', fresh
    );
  end if;

  out_obj := jsonb_build_object(
    'available', true,
    'stamp', q.draft_stamp,
    'revision', q.revision,
    'revisionLabel', q.revision_label,
    'offline', q.offline,
    'pendingPublish', q.pending_publish,
    'can', can_map,
    'publish', case when q.link_status is null then 'windows' else 'here' end,
    'changes', q.changes,
    'catalog', q.catalog,
    'recentAudit', q.recent_audit,
    'syncMeta', fresh
  );
  if q.link_status is not null then
    out_obj := out_obj || jsonb_build_object('link', q.link_status);
  end if;
  return out_obj;
end $$;

create or replace function public.nohut_daily_report_view(
  p_device_id uuid,
  p_client text,
  p_permission_version bigint,
  p_day date default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := public.nohut_jwt_claim('session_id')::uuid;
  u nohut_private.app_users;
  target_day date := coalesce(p_day, (clock_timestamp() at time zone 'Europe/Istanbul')::date);
  r nohut_private.daily_report_summaries;
  can_sales boolean;
  can_finance boolean;
  fresh jsonb;
  is_stale boolean;
  eff_prelim boolean;
  eff_reason text;
  rep jsonb;
  orders_in jsonb;
  platforms_out jsonb;
  orders_out jsonb;
  open_in jsonb;
  open_out jsonb;
  top_in jsonb;
  top_out jsonb;
  out_report jsonb;
begin
  if p_client is distinct from 'yonetici' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'dashboard.view', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if not found then raise exception 'forbidden' using errcode = '42501'; end if;
  if not nohut_private.is_projection_snapshot_visible(u.restaurant_id) then
    raise exception 'initial_sync_not_active' using errcode = '55000';
  end if;
  if not found then raise exception 'forbidden' using errcode = '42501'; end if;

  can_sales := nohut_private.authorize(uid, sid, p_device_id, p_client, 'sales.view', p_permission_version) = 'ok';
  can_finance := nohut_private.authorize(uid, sid, p_device_id, p_client, 'finance.view', p_permission_version) = 'ok';

  select * into r from nohut_private.daily_report_summaries
    where restaurant_id = u.restaurant_id and business_day = target_day;

  fresh := nohut_private.projection_freshness(u.restaurant_id, 'daily_reports', r.source_revision, r.calculated_at);
  if not found then
    return jsonb_build_object(
      'available', false,
      'day', to_char(target_day, 'YYYY-MM-DD'),
      'syncMeta', fresh
    );
  end if;

  is_stale := coalesce((fresh->>'stale')::boolean, true);
  rep := r.report_payload;
  eff_prelim := r.is_preliminary or coalesce((rep->>'preliminary')::boolean, false) or is_stale;
  eff_reason := coalesce(nullif(rep->>'preliminaryReason', ''), case when is_stale then 'Veriler güncel değil' else null end);

  -- Build orders strictly via allowlist
  orders_in := coalesce(rep->'orders', '{}'::jsonb);
  if jsonb_typeof(orders_in->'platforms') = 'array' then
    select coalesce(jsonb_agg(
      case when can_sales then
        jsonb_strip_nulls(jsonb_build_object(
          'source', p->'source',
          'orders', p->'orders',
          'grossCents', p->'grossCents',
          'estimatedNetCents', p->'estimatedNetCents'
        ))
      else
        jsonb_strip_nulls(jsonb_build_object(
          'source', p->'source',
          'orders', p->'orders'
        ))
      end
    ), '[]'::jsonb) into platforms_out
    from jsonb_array_elements(orders_in->'platforms') p;
  else
    platforms_out := '[]'::jsonb;
  end if;

  orders_out := jsonb_build_object(
    'total', orders_in->'total',
    'masa', orders_in->'masa',
    'gelAl', orders_in->'gelAl',
    'online', orders_in->'online',
    'cancelled', orders_in->'cancelled',
    'platforms', platforms_out
  );
  if can_sales and orders_in ? 'averageCents' then
    orders_out := orders_out || jsonb_build_object('averageCents', orders_in->'averageCents');
  end if;

  -- Build openAccounts strictly via allowlist
  open_in := coalesce(rep->'openAccounts', '{}'::jsonb);
  open_out := jsonb_build_object('count', open_in->'count');
  if can_sales and open_in ? 'dueCents' then
    open_out := open_out || jsonb_build_object('dueCents', open_in->'dueCents');
  end if;

  -- Build topProduct strictly via allowlist
  if jsonb_typeof(rep->'topProduct') = 'object' then
    top_in := rep->'topProduct';
    top_out := jsonb_build_object('name', top_in->'name', 'qty', top_in->'qty');
    if can_sales and top_in ? 'cents' then
      top_out := top_out || jsonb_build_object('cents', top_in->'cents');
    end if;
  else
    top_out := null;
  end if;

  -- Assemble base report (always allowed with dashboard.view)
  out_report := jsonb_build_object(
    'businessDate', coalesce(rep->>'businessDate', to_char(r.business_day, 'YYYY-MM-DD')),
    'generatedAt', rep->'generatedAt',
    'closingTime', rep->'closingTime',
    'closed', rep->'closed',
    'preliminary', eff_prelim,
    'preliminaryReason', eff_reason,
    'orders', orders_out,
    'openAccounts', open_out,
    'topProduct', top_out,
    'peakHour', rep->'peakHour'
  );

  if not can_sales then
    out_report := out_report || jsonb_build_object('amountsHidden', true);
  else
    if rep ? 'sales' then out_report := out_report || jsonb_build_object('sales', rep->'sales'); end if;
    if rep ? 'comparison' then out_report := out_report || jsonb_build_object('comparison', rep->'comparison'); end if;
    if rep ? 'hourlyCents' then out_report := out_report || jsonb_build_object('hourlyCents', rep->'hourlyCents'); end if;
    if rep ? 'collections' then out_report := out_report || jsonb_build_object('collections', rep->'collections'); end if;
    if can_finance then
      if rep ? 'expenses' then out_report := out_report || jsonb_build_object('expenses', rep->'expenses'); end if;
      if rep ? 'estimatedResultCents' then out_report := out_report || jsonb_build_object('estimatedResultCents', rep->'estimatedResultCents'); end if;
      if rep ? 'estimateNote' then out_report := out_report || jsonb_build_object('estimateNote', rep->'estimateNote'); end if;
    end if;
  end if;

  return jsonb_build_object(
    'available', true,
    'day', to_char(r.business_day, 'YYYY-MM-DD'),
    'preliminary', eff_prelim,
    'permissions', jsonb_build_object('sales', can_sales, 'finance', can_finance),
    'report', out_report,
    'syncMeta', fresh
  );
end $$;

create or replace function public.nohut_notifications_list(
  p_device_id uuid,
  p_client text,
  p_permission_version bigint,
  p_limit integer default 50
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := public.nohut_jwt_claim('session_id')::uuid;
  u nohut_private.app_users;
  lim integer := greatest(1, least(coalesce(p_limit, 50), 100));
  items_json jsonb;
  unread_cnt integer;
  fresh jsonb;
begin
  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'menu.view', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if not found then raise exception 'forbidden' using errcode = '42501'; end if;
  if not nohut_private.is_projection_snapshot_visible(u.restaurant_id) then
    raise exception 'initial_sync_not_active' using errcode = '55000';
  end if;
  if not found then raise exception 'forbidden' using errcode = '42501'; end if;

  with all_visible as (
    select n.*, (r.read_at is not null) as is_read, r.read_at
      from nohut_private.cloud_notifications n
      left join nohut_private.notification_reads r
        on r.restaurant_id = n.restaurant_id and r.user_id = uid and r.notification_id = n.notification_id
     where n.restaurant_id = u.restaurant_id
       and p_client = any(n.allowed_clients)
       and (n.recipient_employee_local_id is null or n.recipient_employee_local_id = u.pos_employee_id)
       and (
         n.required_permission is null
         or nohut_private.authorize(uid, sid, p_device_id, p_client, n.required_permission, p_permission_version) = 'ok'
       )
  ), paged as (
    select * from all_visible order by created_at desc limit lim
  )
  select
    coalesce((select jsonb_agg(jsonb_build_object(
      'id', p.notification_id,
      'category', p.category,
      'severity', p.severity,
      'title', p.title,
      'body', p.body,
      'deepLink', p.deep_link,
      'createdAt', p.created_at,
      'read', p.is_read,
      'readAt', p.read_at
    ) order by p.created_at desc) from paged p), '[]'::jsonb),
    (select count(*) from all_visible a where not a.is_read)
  into items_json, unread_cnt;

  fresh := nohut_private.projection_freshness(u.restaurant_id, 'notifications');
  return jsonb_build_object(
    'items', items_json,
    'unreadCount', coalesce(unread_cnt, 0),
    'syncMeta', fresh
  );
end $$;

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

create or replace function public.nohut_team_schedule(
  p_device_id uuid, p_client text, p_permission_version bigint,
  p_from date default null, p_to date default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  u nohut_private.app_users;
  today_day date := (clock_timestamp() at time zone 'Europe/Istanbul')::date;
  d_from date := coalesce(p_from, nohut_private.monday_of(today_day));
  d_to date := coalesce(p_to, d_from + 6);
  plans_json jsonb;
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
  if not found then raise exception 'forbidden' using errcode = '42501'; end if;
  if d_to < d_from or d_to - d_from > 62 then
    raise exception 'invalid schedule range' using errcode = '22023';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'employeeName', p.employee_label,
    'date', to_char(p.planned_day, 'YYYY-MM-DD'),
    'start', case when p.day_off then null else lpad((p.start_minute / 60)::text, 2, '0') || ':' || lpad((p.start_minute % 60)::text, 2, '0') end,
    'end', case when p.day_off then null else lpad((p.end_minute / 60)::text, 2, '0') || ':' || lpad((p.end_minute % 60)::text, 2, '0') end,
    'endsNextDay', p.ends_next_day,
    'dayOff', p.day_off
  ) order by p.planned_day, p.start_minute, p.employee_label), '[]'::jsonb)
  into plans_json
  from nohut_private.shift_plans p
  where p.restaurant_id = u.restaurant_id
    and p.planned_day between d_from and d_to
    and not p.cancelled;

  fresh := nohut_private.projection_freshness(u.restaurant_id, 'shift_plans');
  return jsonb_build_object(
    'from', to_char(d_from, 'YYYY-MM-DD'),
    'to', to_char(d_to, 'YYYY-MM-DD'),
    'plans', plans_json,
    'syncMeta', fresh
  );
end $$;

create or replace function public.nohut_payroll_week(
  p_device_id uuid, p_client text, p_permission_version bigint, p_week_start date default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  u nohut_private.app_users;
  today_day date := (clock_timestamp() at time zone 'Europe/Istanbul')::date;
  ws date := nohut_private.monday_of(coalesce(p_week_start, today_day));
  we date := ws + 6;
  rows_json jsonb;
  payments_json jsonb;
  max_rev bigint;
  max_calc timestamptz;
  fresh jsonb;
begin
  if nohut_private.authorize(auth.uid(), public.nohut_jwt_claim('session_id')::uuid,
      p_device_id, p_client, 'payroll.view', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = auth.uid();
  if not found then raise exception 'forbidden' using errcode = '42501'; end if;
  if not nohut_private.is_projection_snapshot_visible(u.restaurant_id) then
    raise exception 'initial_sync_not_active' using errcode = '55000';
  end if;
  if not found then raise exception 'forbidden' using errcode = '42501'; end if;

  select max(s.source_revision), max(s.calculated_at)
    into max_rev, max_calc
    from nohut_private.weekly_workforce_summaries s
   where s.restaurant_id = u.restaurant_id and s.week_start = ws;

  select coalesce(jsonb_agg(jsonb_build_object(
    'employeeId', s.employee_local_id,
    'employeeName', s.employee_name,
    'active', coalesce(e.active, false),
    'weekStart', to_char(s.week_start, 'YYYY-MM-DD'),
    'weekEnd', to_char(s.week_end, 'YYYY-MM-DD'),
    'dueDate', to_char(s.due_date, 'YYYY-MM-DD'),
    'workedMinutes', s.worked_minutes,
    'plannedMinutes', s.planned_minutes,
    'missingRateMinutes', s.missing_rate_minutes,
    'rateComplete', s.rate_complete,
    'payType', s.pay_type,
    'rateCents', s.rate_kurus,
    'earnedCents', s.earned_kurus,
    'paidCents', s.paid_kurus,
    'advanceCents', s.advance_kurus,
    'overpaidCents', s.overpaid_kurus,
    'remainingCents', s.remaining_kurus,
    'financialStatus', s.financial_status,
    'reviewStatus', s.review_status,
    'submissionStatus', s.submission_status,
    'submittedAt', s.submitted_at,
    'overdue', s.overdue,
    'legacy', s.legacy,
    'lastPaidOn', case when s.last_paid_on is null then null else to_char(s.last_paid_on, 'YYYY-MM-DD') end
  ) order by s.employee_name, s.employee_local_id), '[]'::jsonb)
  into rows_json
  from nohut_private.weekly_workforce_summaries s
  left join nohut_private.employees e
    on e.restaurant_id = s.restaurant_id and e.employee_id = s.employee_id
  where s.restaurant_id = u.restaurant_id
    and s.week_start = ws
    and (s.payroll_eligible or s.paid_kurus > 0 or s.legacy)
    and (coalesce(e.active, false) or s.worked_minutes > 0 or s.paid_kurus <> 0);

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', p.source_reference,
    'employeeId', x.local_id,
    'employeeName', p.employee_name_at_record,
    'weekStart', to_char(p.week_start, 'YYYY-MM-DD'),
    'paidOn', to_char(p.paid_on, 'YYYY-MM-DD'),
    'kind', p.kind,
    'method', p.method,
    'cashCents', p.cash_kurus,
    'bankCents', p.bank_kurus,
    'amountCents', p.amount_kurus,
    'reverses', orig.source_reference,
    'note', p.note,
    'createdAt', p.recorded_at,
    'createdBy', p.actor_label
  ) order by p.recorded_at, p.source_reference), '[]'::jsonb)
  into payments_json
  from nohut_private.payroll_payments p
  join nohut_private.employee_source_ids x
    on x.restaurant_id = p.restaurant_id and x.employee_id = p.employee_id
  left join nohut_private.payroll_payments orig
    on orig.restaurant_id = p.restaurant_id and orig.payment_id = p.reverses_id
  where p.restaurant_id = u.restaurant_id and p.week_start = ws;

  fresh := nohut_private.projection_freshness(u.restaurant_id, 'workforce_summaries', max_rev, max_calc);

  return jsonb_build_object(
    'ok', true,
    'weekStart', to_char(ws, 'YYYY-MM-DD'),
    'weekEnd', to_char(we, 'YYYY-MM-DD'),
    'today', to_char(today_day, 'YYYY-MM-DD'),
    'rows', rows_json,
    'payments', payments_json,
    'syncMeta', fresh
  );
end $$;

create or replace function public.nohut_sales_analytics_view(
  p_device_id uuid,
  p_client text,
  p_permission_version bigint,
  p_range text default 'week'
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := public.nohut_jwt_claim('session_id')::uuid;
  auth_code text;
  u nohut_private.app_users;
  v_range text := coalesce(nullif(btrim(p_range), ''), 'week');
  snap nohut_private.sales_analytics_snapshots;
begin
  if v_range not in ('week', 'last4', 'month', 'today') then
    raise exception 'invalid_sales_range' using errcode = '22023';
  end if;

  auth_code := nohut_private.authorize(uid, sid, p_device_id, p_client, 'sales.view', p_permission_version);
  if auth_code <> 'ok' then
    return jsonb_build_object('status', 'forbidden', 'code', auth_code);
  end if;

  select * into u from nohut_private.app_users where user_id = uid;
  if not nohut_private.is_projection_snapshot_visible(u.restaurant_id) then
    return jsonb_build_object(
      'status', 'ok',
      'sales', null,
      'syncMeta', jsonb_build_object('range', v_range, 'hasData', false, 'reason', 'initial_sync_not_active')
    );
  end if;

  select * into snap
    from nohut_private.sales_analytics_snapshots
   where restaurant_id = u.restaurant_id and range_key = v_range;

  if snap.restaurant_id is null then
    return jsonb_build_object(
      'status', 'ok',
      'sales', null,
      'syncMeta', jsonb_build_object('range', v_range, 'hasData', false)
    );
  end if;

  return jsonb_build_object(
    'status', 'ok',
    'sales', jsonb_build_object(
      'range', snap.range_key,
      'businessDay', to_char(snap.business_day, 'YYYY-MM-DD'),
      'from', to_char(snap.from_day, 'YYYY-MM-DD'),
      'to', to_char(snap.to_day, 'YYYY-MM-DD'),
      'daily', snap.daily,
      'topProducts', snap.top_products,
      'heatmap', snap.heatmap,
      'platforms', snap.platforms,
      'totals', snap.totals,
      'note', snap.note,
      'calculatedAt', to_char(snap.calculated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    ),
    'syncMeta', jsonb_build_object(
      'range', snap.range_key,
      'hasData', true,
      'sourceRevision', snap.source_revision,
      'updatedAt', to_char(snap.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    )
  );
end $$;

create or replace function public.nohut_personal_performance_view(
  p_device_id uuid,
  p_client text,
  p_permission_version bigint,
  p_range text default 'day'
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := public.nohut_jwt_claim('session_id')::uuid;
  auth_code text;
  u nohut_private.app_users;
  v_range text := coalesce(nullif(btrim(p_range), ''), 'day');
  snap nohut_private.performance_snapshots;
  my_row jsonb;
begin
  if v_range not in ('day', 'week', 'month') then
    raise exception 'invalid_performance_range' using errcode = '22023';
  end if;

  auth_code := nohut_private.authorize(uid, sid, p_device_id, p_client, 'shifts.self', p_permission_version);
  if auth_code <> 'ok' then
    return jsonb_build_object('status', 'forbidden', 'code', auth_code);
  end if;

  select * into u from nohut_private.app_users where user_id = uid;
  if not nohut_private.is_projection_snapshot_visible(u.restaurant_id) then
    return jsonb_build_object(
      'status', 'ok',
      'performance', null,
      'syncMeta', jsonb_build_object('range', v_range, 'hasData', false, 'reason', 'initial_sync_not_active')
    );
  end if;
  if u.pos_employee_id is null then
    return jsonb_build_object(
      'status', 'ok',
      'performance', null,
      'syncMeta', jsonb_build_object('range', v_range, 'hasData', false)
    );
  end if;

  select * into snap
    from nohut_private.performance_snapshots
   where restaurant_id = u.restaurant_id and range_key = v_range;

  if snap.restaurant_id is null then
    return jsonb_build_object(
      'status', 'ok',
      'performance', null,
      'syncMeta', jsonb_build_object('range', v_range, 'hasData', false)
    );
  end if;

  select elem into my_row
    from jsonb_array_elements(snap.people) elem
   where (elem->>'employeeId')::integer = u.pos_employee_id
   limit 1;

  if my_row is null then
    return jsonb_build_object(
      'status', 'ok',
      'performance', jsonb_build_object(
        'range', snap.range_key,
        'from', to_char(snap.from_day, 'YYYY-MM-DD'),
        'to', to_char(snap.to_day, 'YYYY-MM-DD'),
        'orders', 0, 'tables', 0, 'pickups', 0, 'additions', 0, 'cancelled', 0,
        'openOrders', 0, 'salesCents', 0, 'averageCents', null,
        'activeDays', 0, 'workedMinutes', 0,
        'collectionsAttributed', false,
        'note', snap.note
      ),
      'syncMeta', jsonb_build_object(
        'range', snap.range_key,
        'hasData', true,
        'sourceRevision', snap.source_revision,
        'updatedAt', to_char(snap.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
      )
    );
  end if;

  return jsonb_build_object(
    'status', 'ok',
    'performance', jsonb_build_object(
      'range', snap.range_key,
      'from', to_char(snap.from_day, 'YYYY-MM-DD'),
      'to', to_char(snap.to_day, 'YYYY-MM-DD'),
      'orders', coalesce((my_row->>'orders')::int, 0),
      'tables', coalesce((my_row->>'tables')::int, 0),
      'pickups', coalesce((my_row->>'pickups')::int, 0),
      'additions', coalesce((my_row->>'additions')::int, 0),
      'cancelled', coalesce((my_row->>'cancelled')::int, 0),
      'openOrders', coalesce((my_row->>'openOrders')::int, 0),
      'salesCents', coalesce((my_row->>'salesCents')::bigint, 0),
      'averageCents', my_row->'averageCents',
      'activeDays', coalesce((my_row->>'activeDays')::int, 0),
      'workedMinutes', coalesce((my_row->>'workedMinutes')::int, 0),
      'collectionsAttributed', false,
      'note', snap.note
    ),
    'syncMeta', jsonb_build_object(
      'range', snap.range_key,
      'hasData', true,
      'sourceRevision', snap.source_revision,
      'updatedAt', to_char(snap.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    )
  );
end $$;

create or replace function public.nohut_team_performance_view(
  p_device_id uuid,
  p_client text,
  p_permission_version bigint,
  p_range text default 'day'
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := public.nohut_jwt_claim('session_id')::uuid;
  auth_code text;
  u nohut_private.app_users;
  v_range text := coalesce(nullif(btrim(p_range), ''), 'day');
  snap nohut_private.performance_snapshots;
begin
  if v_range not in ('day', 'week', 'month') then
    raise exception 'invalid_performance_range' using errcode = '22023';
  end if;

  auth_code := nohut_private.authorize(uid, sid, p_device_id, p_client, 'staff.view', p_permission_version);
  if auth_code <> 'ok' then
    return jsonb_build_object('status', 'forbidden', 'code', auth_code);
  end if;

  select * into u from nohut_private.app_users where user_id = uid;
  if not nohut_private.is_projection_snapshot_visible(u.restaurant_id) then
    return jsonb_build_object(
      'status', 'ok',
      'team', null,
      'syncMeta', jsonb_build_object('range', v_range, 'hasData', false, 'reason', 'initial_sync_not_active')
    );
  end if;

  select * into snap
    from nohut_private.performance_snapshots
   where restaurant_id = u.restaurant_id and range_key = v_range;

  if snap.restaurant_id is null then
    return jsonb_build_object(
      'status', 'ok',
      'team', null,
      'syncMeta', jsonb_build_object('range', v_range, 'hasData', false)
    );
  end if;

  return jsonb_build_object(
    'status', 'ok',
    'team', jsonb_build_object(
      'range', snap.range_key,
      'businessDay', to_char(snap.business_day, 'YYYY-MM-DD'),
      'from', to_char(snap.from_day, 'YYYY-MM-DD'),
      'to', to_char(snap.to_day, 'YYYY-MM-DD'),
      'people', snap.people,
      'unassigned', snap.unassigned,
      'totals', snap.totals,
      'note', snap.note,
      'calculatedAt', to_char(snap.calculated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    ),
    'syncMeta', jsonb_build_object(
      'range', snap.range_key,
      'hasData', true,
      'sourceRevision', snap.source_revision,
      'updatedAt', to_char(snap.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    )
  );
end $$;

commit;
