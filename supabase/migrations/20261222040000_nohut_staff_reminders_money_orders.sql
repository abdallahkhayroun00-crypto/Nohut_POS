-- Owner 2026-12-22, for the phones:
--  * "Bu Ay" opens every order of the month, with Brüt and Net.
--  * Reminders also while Nohut POS is off: Çıkış not written after 23:00, a
--    week sent by an employee, Monday's summary of last week.
--  * "Avans ve alacak": an employee writes what they paid for the restaurant
--    or asks for an advance; Yönetici marks it paid (Nakit / IBAN).
--  * "Parayı aldım": the employee says what arrived and how (Nakit / IBAN). It
--    counts without a second confirmation; Yönetici is told and can correct it.
--  * An employee corrects their own name (Nohut POS writes it).
-- New table and functions; no order, payment, shift or account row changes.

-- ------------------------------------------------------------ small helpers
create function nohut_private.tl(p bigint) returns text
language sql immutable set search_path = '' as $$
  select case when p < 0 then '-' else '' end
    || replace(to_char(abs(p) / 100, 'FM999,999,999,990'), ',', '.')
    || case when abs(p) % 100 = 0 then '' else ',' || lpad((abs(p) % 100)::text, 2, '0') end || ' ₺'
$$;
create function nohut_private.hours_text(p integer) returns text
language sql immutable set search_path = '' as $$
  select (p / 60) || ' sa' || case when p % 60 = 0 then '' else ' ' || (p % 60) || ' dk' end
$$;
create function nohut_private.day_text(p date) returns text
language sql immutable set search_path = '' as $$
  select extract(day from p)::int || ' ' || (array['Oca','Şub','Mar','Nis','May','Haz','Tem','Ağu','Eyl','Eki','Kas','Ara'])[extract(month from p)::int]
$$;

-- One notification, pushed once. Null recipient = everyone allowed.
create function nohut_private.notify_app(p_restaurant uuid, p_id text, p_category text, p_severity text,
  p_permission text, p_clients text[], p_recipient bigint, p_title text, p_body text, p_at timestamptz)
returns boolean language plpgsql set search_path = '' as $$
begin
  insert into nohut_private.cloud_notifications(restaurant_id, notification_id, category, severity,
    required_permission, allowed_clients, recipient_employee_local_id, title, body, created_at, source_revision)
  values (p_restaurant, p_id, p_category, p_severity, p_permission, p_clients, p_recipient,
    left(p_title, 200), left(p_body, 1000), p_at, 1)
  on conflict do nothing;
  if not found then return false; end if;
  insert into nohut_private.app_push_outbox(restaurant_id, notification_id) values (p_restaurant, p_id)
  on conflict do nothing;
  return true;
end $$;

-- A message to one person reaches them with Varım off too.
do $$
declare f text; g text;
begin
  f := pg_get_functiondef('nohut_private.app_push_claim(uuid)'::regprocedure);
  g := replace(f, 'and nohut_private.wants_alerts(u.user_id)',
    'and (n.recipient_employee_local_id is not null or nohut_private.wants_alerts(u.user_id))');
  if g = f then raise exception 'app_push_claim: anchor not found'; end if;
  execute g;
  -- The scheduled function sends whatever still waits, not only its own news.
  f := pg_get_functiondef('public.nohut_trendyol_live_store(uuid, jsonb, jsonb, text)'::regprocedure);
  g := replace(f, '  get diagnostics queued = row_count;',
    '  select count(*) into queued from nohut_private.app_push_outbox o
   where o.restaurant_id = p_restaurant and o.claimed_at is null and o.created_at > now() - interval ''30 minutes'';');
  if g = f then raise exception 'live_store: anchor not found'; end if;
  execute g;
end $$;

-- ---------------------------------------------------------------- reminders
create function nohut_private.staff_reminders(p_now timestamptz default now())
returns integer language plpgsql security definer set search_path = '' as $$
declare
  ist timestamp := p_now at time zone 'Europe/Istanbul';
  last_week date := nohut_private.monday_of(ist::date) - 7;
  week_name text := nohut_private.day_text(last_week) || ' – ' || nohut_private.day_text(last_week + 6);
  sent integer := 0;
  r record;
begin
  -- 1. Çıkış: from 23:00 until 04:00, once per Mesai day.
  if ist::time >= '23:00' or ist::time < '04:00' then
    for r in
      with writes as (
        select c.request_id, c.issued_at, c.envelope->'payload' as p, a.restaurant_id, a.pos_employee_id
          from nohut_private.commands c
          join nohut_private.app_users a on a.user_id::text = c.envelope->>'actor_user_id'
         where c.issued_at > p_now - interval '36 hours' and c.envelope->>'action_type' in ('work_save', 'work_void')
           and (c.state = 'confirmed' or c.state in ('pending', 'processing') and c.expires_at > p_now)
      ), running as (
        select s.restaurant_id, e.local_id as emp, s.shift_id::text as id, s.started_at
          from nohut_private.shifts s
          join nohut_private.employee_source_ids e on e.restaurant_id = s.restaurant_id and e.employee_id = s.employee_id
         where s.ended_at is null and not s.voided
        union
        select w.restaurant_id, w.pos_employee_id, 'mw_' || w.request_id,
               ((w.p->>'date') || ' ' || (w.p->>'start'))::timestamp at time zone 'Europe/Istanbul'
          from writes w
         where w.p->>'action' = 'work_save' and w.p->>'end' = '' and not w.p ? 'id'
           and not exists (select 1 from nohut_private.shifts s where s.shift_id::text = 'mw_' || w.request_id)
      )
      select distinct on (x.restaurant_id, x.emp) x.* from running x
       where x.emp is not null and x.started_at between p_now - interval '20 hours' and p_now
         and not exists (select 1 from writes w where w.p->>'id' = x.id
           and (w.p->>'action' = 'work_void' or w.p->>'end' <> ''))
       order by x.restaurant_id, x.emp, x.started_at desc
    loop
      if nohut_private.notify_app(r.restaurant_id,
        'checkout:' || r.emp || ':' || (r.started_at at time zone 'Europe/Istanbul')::date,
        'personal', 'warning', null, array['personel', 'yonetici'], r.emp, 'Çıkış saatinizi yazmadınız',
        'Giriş ' || to_char(r.started_at at time zone 'Europe/Istanbul', 'HH24:MI') ||
        '. Çıktıysanız Ana Sayfa’da Çıkış › Saat seç ile yazın.', p_now) then sent := sent + 1; end if;
    end loop;
  end if;

  -- 2. A week sent (or sent again). Same ids as Nohut POS, so one alert.
  for r in
    select c.request_id, a.restaurant_id, a.pos_employee_id as emp, c.issued_at,
           (c.envelope->'payload'->>'weekStart')::date as week,
           coalesce((c.envelope->'payload'->>'noWork')::boolean, false) as no_work,
           coalesce(e.display_name, a.username) as name,
           (select count(*) from nohut_private.commands o
             where o.envelope->>'actor_user_id' = c.envelope->>'actor_user_id' and o.envelope->>'action_type' = 'week_submit'
               and o.envelope->'payload'->>'weekStart' = c.envelope->'payload'->>'weekStart'
               and o.issued_at < c.issued_at and o.state in ('pending', 'processing', 'confirmed')) as nth
      from nohut_private.commands c
      join nohut_private.app_users a on a.user_id::text = c.envelope->>'actor_user_id'
      left join nohut_private.employee_source_ids i on i.restaurant_id = a.restaurant_id and i.local_id = a.pos_employee_id
      left join nohut_private.employees e on e.restaurant_id = i.restaurant_id and e.employee_id = i.employee_id
     where c.envelope->>'action_type' = 'week_submit' and c.issued_at between p_now - interval '30 minutes' and p_now
       and c.state in ('pending', 'processing', 'confirmed') and a.pos_employee_id is not null
  loop
    if nohut_private.notify_app(r.restaurant_id, 'tsw:' || r.emp || ':' || r.week || ':' || r.nth, 'shift', 'info',
      'shifts.manage', array['windows', 'yonetici'], null,
      r.name || case when r.no_work then ' bu hafta çalışmadığını bildirdi'
        when r.nth = 0 then ' haftalık mesaisini gönderdi' else ' haftalık mesaisini güncelledi' end,
      nohut_private.day_text(r.week) || ' – ' || nohut_private.day_text(r.week + 6), r.issued_at)
    then sent := sent + 1; end if;
  end loop;

  -- 2b. "Parayı aldım" from an employee. Yönetici hears it at once, also with
  -- Nohut POS off; the POS writes the payment when it is on.
  for r in
    select c.request_id, a.restaurant_id, c.issued_at, c.envelope->'payload' as p, coalesce(e.display_name, a.username) as name
      from nohut_private.commands c
      join nohut_private.app_users a on a.user_id::text = c.envelope->>'actor_user_id'
      left join nohut_private.employee_source_ids i on i.restaurant_id = a.restaurant_id and i.local_id = a.pos_employee_id
      left join nohut_private.employees e on e.restaurant_id = i.restaurant_id and e.employee_id = i.employee_id
     where c.envelope->>'action_type' = 'pay_received' and c.issued_at between p_now - interval '30 minutes' and p_now
       and c.state in ('pending', 'processing', 'confirmed')
  loop
    if nohut_private.notify_app(r.restaurant_id, 'received:' || r.request_id, 'payroll', 'info', 'payroll.manage',
      array['windows', 'yonetici'], null,
      r.name || case r.p->>'kind' when 'Avans' then ' avans aldı · ' else ' maaşını aldı · ' end || nohut_private.tl((r.p->>'amountCents')::bigint),
      case r.p->>'method' when 'Nakit' then 'Nakit' else 'IBAN havale' end || ' · ' || nohut_private.day_text((r.p->>'paidOn')::date)
        || ' · hafta ' || nohut_private.day_text((r.p->>'weekStart')::date) || '. Yanlışsa Haftalık Maaş Ödemeleri’nden düzeltin.', r.issued_at)
    then sent := sent + 1; end if;
  end loop;

  -- 3. Monday from 10:00: last week, person by person.
  if extract(isodow from ist) = 1 and ist::time >= '10:00' then
    for r in
      with w as (
        select s.*, (select p.method from nohut_private.payroll_payments p
            where p.restaurant_id = s.restaurant_id and p.employee_id = s.employee_id and p.deleted_at is null
              and p.amount_kurus > 0 order by p.paid_on desc, p.recorded_at desc limit 1) as last_method
          from nohut_private.weekly_workforce_summaries s
         where s.week_start = last_week and s.payroll_eligible and s.worked_minutes > 0)
      select w.restaurant_id, string_agg(w.employee_name || ': ' || nohut_private.hours_text(w.worked_minutes)
          || coalesce(' · ' || nohut_private.tl(w.earned_kurus), '') || ' · ' || w.financial_status
          || case when w.remaining_kurus > 0 and w.last_method is not null then ' (son ödeme: ' || w.last_method || ')' else '' end,
          E'\n' order by w.employee_name) as body,
        count(*) filter (where w.remaining_kurus > 0) as unpaid, sum(w.remaining_kurus) as due
        from w group by w.restaurant_id
    loop
      if nohut_private.notify_app(r.restaurant_id, 'weeksum:' || last_week, 'payroll', 'warning', 'payroll.view',
        array['windows', 'yonetici'], null, 'Geçen hafta · ' || week_name,
        r.body || case when r.unpaid > 0 then E'\nÖdenecek ' || nohut_private.tl(r.due::bigint)
          || '. Haftalık Maaş Ödemeleri’nde Nakit veya IBAN havale olarak işaretleyin.' else '' end, p_now)
      then sent := sent + 1; end if;
    end loop;
    for r in select * from nohut_private.weekly_workforce_summaries s
      where s.week_start = last_week and s.payroll_eligible and s.worked_minutes > 0
    loop
      if nohut_private.notify_app(r.restaurant_id, 'myweek:' || r.employee_local_id || ':' || last_week, 'personal', 'info',
        'payroll.self.view', array['personel', 'yonetici'], r.employee_local_id,
        'Geçen haftanız · ' || nohut_private.hours_text(r.worked_minutes),
        (week_name || coalesce(' · ' || nohut_private.tl(r.earned_kurus), '') || ' · ' || r.financial_status
          || case when r.submission_status in ('Taslak', 'Değişti') then '. Mesainizi henüz göndermediniz.' else '' end)::text, p_now)
      then sent := sent + 1; end if;
    end loop;
  end if;
  return sent;
end $$;

-- ------------------------------------------------- Avans ve dükkandan alacak
create table nohut_private.staff_claims (
  claim_id uuid primary key,
  restaurant_id uuid not null references nohut_private.restaurants,
  user_id uuid not null references nohut_private.app_users(user_id) on delete cascade,
  employee_local_id integer not null,
  employee_name text not null,
  kind text not null check (kind in ('masraf', 'avans')),
  spent_on date not null,
  amount_kurus bigint not null check (amount_kurus between 1 and 10000000),
  what text not null check (length(btrim(what)) between 1 and 200),
  place text check (length(place) <= 120),
  state text not null default 'open' check (state in ('open', 'paid', 'rejected', 'cancelled')),
  method text check (method in ('Nakit', 'Havale/EFT')),
  decided_at timestamptz,
  decided_by uuid,
  created_at timestamptz not null default now(),
  check ((state = 'open') = (decided_at is null)),
  check ((state = 'paid') = (method is not null))
);
create index staff_claims_restaurant_idx on nohut_private.staff_claims(restaurant_id, state, created_at desc);
do $$ begin
  alter table nohut_private.staff_claims enable row level security;
  alter table nohut_private.staff_claims force row level security;
  execute format('create policy staff_claims_owner on nohut_private.staff_claims for all to %I using (true) with check (true)', current_user);
end $$;
revoke all on nohut_private.staff_claims from public, anon, authenticated, service_role;

create function nohut_private.claim_json(c nohut_private.staff_claims) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('id', c.claim_id, 'employeeId', c.employee_local_id, 'name', c.employee_name, 'kind', c.kind,
    'date', to_char(c.spent_on, 'YYYY-MM-DD'), 'amountCents', c.amount_kurus, 'what', c.what, 'place', c.place,
    'state', c.state, 'method', c.method, 'createdAt', c.created_at, 'decidedAt', c.decided_at)
$$;

create function public.nohut_staff_money_view(p_device_id uuid, p_client text, p_permission_version bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  can_pay boolean;
  boss boolean;
begin
  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  can_pay := nohut_private.authorize(uid, sid, p_device_id, p_client, 'payroll.self.view', p_permission_version) = 'ok';
  boss := nohut_private.authorize(uid, sid, p_device_id, p_client, 'payroll.manage', p_permission_version) = 'ok';
  return jsonb_build_object('status', 'ok', 'linked', u.pos_employee_id is not null, 'manage', boss,
    'today', to_char((now() at time zone 'Europe/Istanbul')::date, 'YYYY-MM-DD'),
    'claims', (select coalesce(jsonb_agg(nohut_private.claim_json(c) order by c.created_at desc), '[]'::jsonb)
       from nohut_private.staff_claims c where c.user_id = uid and (c.state = 'open' or c.created_at > now() - interval '120 days')),
    'payments', case when can_pay then (
       select coalesce(jsonb_agg(jsonb_build_object('kind', p.kind, 'method', p.method, 'amountCents', p.amount_kurus,
           'paidOn', to_char(p.paid_on, 'YYYY-MM-DD'), 'weekStart', to_char(p.week_start, 'YYYY-MM-DD'), 'note', p.note)
           order by p.paid_on desc, p.recorded_at desc), '[]'::jsonb)
         from nohut_private.payroll_payments p
         join nohut_private.employee_source_ids i on i.restaurant_id = p.restaurant_id and i.employee_id = p.employee_id
        where p.restaurant_id = u.restaurant_id and i.local_id = u.pos_employee_id and p.deleted_at is null
          and p.paid_on > current_date - 120) else '[]'::jsonb end,
    -- Written by the person, not in the POS copy yet (or refused by it).
    'received', (select coalesce(jsonb_agg(jsonb_build_object('requestId', c.request_id, 'kind', c.envelope->'payload'->>'kind',
           'method', c.envelope->'payload'->>'method', 'amountCents', (c.envelope->'payload'->>'amountCents')::bigint,
           'paidOn', c.envelope->'payload'->>'paidOn', 'weekStart', c.envelope->'payload'->>'weekStart',
           'state', case when c.state = 'pending' and c.expires_at <= now() then 'expired' else c.state end,
           'message', c.result->>'message') order by c.issued_at desc), '[]'::jsonb)
         from nohut_private.commands c
        where c.envelope->>'actor_user_id' = uid::text and c.envelope->>'action_type' = 'pay_received'
          and c.issued_at > now() - interval '8 days'
          and (c.state <> 'confirmed' or c.issued_at > now() - interval '10 minutes')
          and not exists (select 1 from nohut_private.payroll_payments x
            where x.restaurant_id = u.restaurant_id and x.source_reference = 'pp_' || c.request_id)),
    'team', case when boss then (
       select coalesce(jsonb_agg(nohut_private.claim_json(c) order by (c.state = 'open') desc, c.created_at desc), '[]'::jsonb)
         from nohut_private.staff_claims c where c.restaurant_id = u.restaurant_id and c.state <> 'cancelled'
          and (c.state = 'open' or c.decided_at > now() - interval '45 days')) else null end);
end $$;

-- p_id is made by the phone: sending the same form twice adds one row.
create function public.nohut_staff_claim_save(p_device_id uuid, p_client text, p_permission_version bigint,
  p_id uuid, p_kind text, p_day date, p_amount bigint, p_what text, p_place text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  u nohut_private.app_users;
  who text;
  today date := (now() at time zone 'Europe/Istanbul')::date;
begin
  if nohut_private.authorize(uid, nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
      p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if u.pos_employee_id is null then return jsonb_build_object('status', 'not_linked'); end if;
  if p_id is null or p_kind is null or p_kind not in ('masraf', 'avans') or p_day is null or p_day > today or p_day < today - 120
    or p_amount is null or p_amount not between 1 and 10000000
    or length(btrim(coalesce(p_what, ''))) not between 1 and 200 or length(coalesce(p_place, '')) > 120 then
    raise exception 'invalid claim' using errcode = '22023';
  end if;
  if (select count(*) from nohut_private.staff_claims where user_id = uid and state = 'open') >= 50 then
    return jsonb_build_object('status', 'too_many');
  end if;
  select e.display_name into who from nohut_private.employee_source_ids i
    join nohut_private.employees e on e.restaurant_id = i.restaurant_id and e.employee_id = i.employee_id
   where i.restaurant_id = u.restaurant_id and i.local_id = u.pos_employee_id;
  who := coalesce(who, u.username);
  insert into nohut_private.staff_claims(claim_id, restaurant_id, user_id, employee_local_id, employee_name, kind, spent_on, amount_kurus, what, place)
  values (p_id, u.restaurant_id, uid, u.pos_employee_id, who, p_kind, p_day, p_amount, btrim(p_what), nullif(btrim(coalesce(p_place, '')), ''))
  on conflict do nothing;
  if found then
    perform nohut_private.notify_app(u.restaurant_id, 'claim:' || p_id, 'payroll', 'info', 'payroll.manage', array['windows', 'yonetici'], null,
      who || case p_kind when 'avans' then ' avans istiyor · ' else ' dükkan için ödedi · ' end || nohut_private.tl(p_amount),
      nohut_private.day_text(p_day) || ' · ' || btrim(p_what) || coalesce(' · ' || nullif(btrim(coalesce(p_place, '')), ''), ''), now());
  end if;
  return jsonb_build_object('status', 'ok');
end $$;

-- paid / rejected: payroll.manage. cancelled: the person's own open row.
-- The person may also say "aldım" on their own row (owner 2026-12-22): paid,
-- with the method, no second confirmation; Yönetici is told.
create function public.nohut_staff_claim_decide(p_device_id uuid, p_client text, p_permission_version bigint,
  p_id uuid, p_state text, p_method text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  u nohut_private.app_users;
  c nohut_private.staff_claims;
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  boss boolean;
begin
  if p_state is null or p_state not in ('paid', 'rejected', 'cancelled')
    or (p_state = 'paid') is distinct from (p_method is not null) or p_method not in ('Nakit', 'Havale/EFT') then
    raise exception 'invalid decision' using errcode = '22023';
  end if;
  boss := p_state <> 'cancelled' and nohut_private.authorize(uid, sid, p_device_id, p_client, 'payroll.manage', p_permission_version) is not distinct from 'ok';
  if not boss and (p_state = 'rejected'
      or nohut_private.authorize(uid, sid, p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok') then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  select * into c from nohut_private.staff_claims x where x.claim_id = p_id and x.restaurant_id = u.restaurant_id
    and (boss or x.user_id = uid) for update;
  if not found then return jsonb_build_object('status', 'not_found'); end if;
  if c.state <> 'open' then return jsonb_build_object('status', case when c.state = p_state then 'ok' else 'already_decided' end); end if;
  update nohut_private.staff_claims set state = p_state, method = p_method, decided_at = now(), decided_by = uid where claim_id = p_id;
  if p_state = 'paid' and not boss then
    perform nohut_private.notify_app(u.restaurant_id, 'claim:' || p_id || ':received', 'payroll', 'info', 'payroll.manage',
      array['windows', 'yonetici'], null, c.employee_name || ' parasını aldı · ' || nohut_private.tl(c.amount_kurus),
      case p_method when 'Nakit' then 'Nakit' else 'IBAN havale' end || ' · ' || nohut_private.day_text(c.spent_on) || ' · ' || c.what, now());
  elsif p_state <> 'cancelled' then
    perform nohut_private.notify_app(u.restaurant_id, 'claim:' || p_id || ':' || p_state, 'personal', 'info', null,
      array['personel', 'yonetici'], c.employee_local_id,
      case p_state when 'paid' then nohut_private.tl(c.amount_kurus) || ' ödendi · ' || case p_method when 'Nakit' then 'Nakit' else 'IBAN havale' end
        else nohut_private.tl(c.amount_kurus) || ' talebi kabul edilmedi' end,
      nohut_private.day_text(c.spent_on) || ' · ' || c.what, now());
  end if;
  return jsonb_build_object('status', 'ok');
end $$;

-- --------------------------------------------------------- orders of a month
-- What each platform keeps, as Finans calculated that month (0..1).
create function nohut_private.platform_cut(p_restaurant uuid, p_channel text, p_month text) returns numeric
language sql stable security definer set search_path = '' as $$
  select (x->>'deductionCents')::numeric / nullif((x->>'grossCents')::numeric, 0)
    from nohut_private.finance_month_snapshots f, jsonb_array_elements(coalesce(f.view->'platforms', '[]'::jsonb)) x
   where f.restaurant_id = p_restaurant and f.month_key = p_month
     and x->>'source' = case p_channel when 'trendyol' then 'Trendyol Go' when 'yemeksepeti' then 'Yemeksepeti' when 'migros' then 'Migros Yemek' end
   limit 1
$$;

create function public.nohut_owner_orders_view(p_device_id uuid, p_client text, p_permission_version bigint, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  rid uuid;
begin
  if nohut_private.authorize(uid, nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
      p_device_id, p_client, 'sales.view', p_permission_version) is distinct from 'ok' then
    return jsonb_build_object('status', 'forbidden');
  end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 31 then
    raise exception 'invalid period' using errcode = '22023';
  end if;
  select restaurant_id into rid from nohut_private.app_users where user_id = uid;
  return jsonb_build_object('status', 'ok', 'from', p_from, 'to', p_to, 'orders', (
    select coalesce(jsonb_agg(jsonb_build_object(
        'id', q.order_id, 'channel', q.channel, 'number', q.daily_number, 'day', to_char(q.business_day, 'YYYY-MM-DD'),
        'time', to_char(q.opened_at at time zone 'Europe/Istanbul', 'HH24:MI'), 'table', q.table_no,
        'status', q.status, 'cancelled', q.gone, 'grossCents', q.gross, 'paidCents', q.paid, 'cut', round(q.cut, 6), 'items', q.items)
        order by q.business_day desc, q.opened_at desc), '[]'::jsonb)
      from (
        select o.order_id, o.channel, o.daily_number, o.business_day, o.opened_at, o.status,
               (select t.label from nohut_private.pos_tables t where t.restaurant_id = o.restaurant_id and t.table_id = o.table_id) as table_no,
               o.cancelled or o.channel not in ('masa', 'gel_al') and o.status in ('Cancelled', 'UnSupplied') as gone,
               coalesce(o.total_kurus, 0) as gross,
               case when o.channel in ('masa', 'gel_al') then coalesce(o.paid_kurus, 0) end as paid,
               case when o.channel in ('masa', 'gel_al') then 0 else m.cut end as cut,
               (select string_agg(i.qty || '× ' || i.sale_label, ', ' order by i.item_id) from nohut_private.order_items i
                 where i.restaurant_id = o.restaurant_id and i.order_id = o.order_id and not i.voided and i.deleted_at is null and i.qty > 0) as items
          from nohut_private.orders o
          left join lateral (select nohut_private.platform_cut(rid, o.channel, to_char(o.business_day, 'YYYY-MM')) as cut) m
            on o.channel not in ('masa', 'gel_al')
         where o.restaurant_id = rid and o.deleted_at is null and o.business_day between p_from and p_to
           and (o.channel in ('masa', 'gel_al') or o.cancelled or o.status in ('Delivered', 'Cancelled', 'UnSupplied'))
         order by o.business_day desc, o.opened_at desc limit 3000) q));
end $$;

-- Order taken -> Teslim Edildi, order taken -> table closed, orders per table
-- (owner 2026-12-22). Forgotten and typed-in rows are not a service time.
create function nohut_private.service_stats(p_restaurant uuid, p_from date, p_to date) returns jsonb
language sql stable security definer set search_path = '' as $$
  with o as (
    select x.channel, x.table_id, coalesce(x.total_kurus, 0) as total,
           extract(epoch from x.delivered_at - x.opened_at) / 60 as delivery,
           case when x.channel = 'masa' then extract(epoch from x.closed_at - x.opened_at) / 60 end as stay
      from nohut_private.orders x
     where x.restaurant_id = p_restaurant and x.deleted_at is null and not x.cancelled
       and x.channel in ('masa', 'gel_al') and x.business_day between p_from and p_to)
  select jsonb_build_object(
    'deliveryMinutes', round(avg(o.delivery) filter (where o.delivery between 1 and 180)),
    'deliveryOrders', count(*) filter (where o.delivery between 1 and 180),
    'stayMinutes', round(avg(o.stay) filter (where o.stay between 1 and 480)),
    'stayOrders', count(*) filter (where o.stay between 1 and 480),
    'tables', (select coalesce(jsonb_agg(jsonb_build_object('table', t.label, 'orders', t.n, 'cents', t.cents) order by t.n desc, t.cents desc, t.label), '[]'::jsonb)
      from (select p.label, count(*) as n, sum(o2.total) as cents from o o2
              join nohut_private.pos_tables p on p.restaurant_id = p_restaurant and p.table_id = o2.table_id group by p.label) t))
    from o
$$;

-- "Bu Ay": the same amount as before plus what is left after the platforms.
do $$
declare f text; g text;
begin
  f := pg_get_functiondef('public.nohut_owner_overview_totals(uuid, text, date)'::regprocedure);
  g := replace(f, $a$    'monthCents', month_cents,$a$, $a$    'service', jsonb_build_object('today', nohut_private.service_stats(rid, d, d), 'month', nohut_private.service_stats(rid, m_from, d)),
    'cuts', jsonb_strip_nulls(jsonb_build_object('Trendyol Go', nohut_private.platform_cut(rid, 'trendyol', to_char(d, 'YYYY-MM')),
      'Yemeksepeti', nohut_private.platform_cut(rid, 'yemeksepeti', to_char(d, 'YYYY-MM')), 'Migros Yemek', nohut_private.platform_cut(rid, 'migros', to_char(d, 'YYYY-MM')))),
    'monthNetCents', (select case when bool_and(z.cut is not null) then sum(z.gross - round(z.gross * z.cut))::bigint end
       from (select case when o.channel in ('masa', 'gel_al') then coalesce(o.paid_kurus, 0) else coalesce(o.total_kurus, 0) end as gross,
                    case when o.channel in ('masa', 'gel_al') then 0
                      else nohut_private.platform_cut(rid, o.channel, to_char(d, 'YYYY-MM')) end as cut
               from nohut_private.orders o
              where o.restaurant_id = rid and o.deleted_at is null and not o.cancelled and o.business_day between m_from and d
                and (o.channel in ('masa', 'gel_al') or o.status = 'Delivered')) z),
    'monthCents', month_cents,$a$);
  if g = f then raise exception 'overview_totals: anchor not found'; end if;
  execute g;
end $$;

-- ------------------------------------------------ Trendyol reviews for Personel
-- Owner 2026-12-22: Personel reads them and is alerted (Varım on). Replying and
-- Google stay with Yönetici.
update nohut_private.operation_catalogue set default_roles = array['Personel', 'Müdür', 'Yönetici']::text[]
 where operation_id = 'reviews.view';
insert into nohut_private.user_grants(user_id, operation_id, granted_by)
select u.user_id, 'reviews.view', coalesce((select o.user_id from nohut_private.app_users o where o.restaurant_id = u.restaurant_id and o.is_owner limit 1), u.user_id)
  from nohut_private.app_users u where u.role_template = 'Personel'
on conflict do nothing;
do $$
declare f text; g text;
begin
  select pg_get_functiondef(p.oid) into f from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'nohut_trendyol_live_store';
  g := replace(replace(f, 'end, ''reviews.reply'',', 'end, ''reviews.view'','),
    'case f.category when ''review'' then array[''windows'', ''yonetici'']
             else array[''windows'', ''personel'', ''yonetici''] end', 'array[''windows'', ''personel'', ''yonetici'']');
  if g not like '%end, ''reviews.view'',%' or g like '%when ''review'' then array%' then raise exception 'trendyol_live_store: anchor not found'; end if;
  execute g;
end $$;

-- ------------------------------------------- online orders during one's Mesai
-- Owner 2026-12-22: Performansım also shows the Trendyol / Yemeksepeti / Migros
-- orders that came while the person was at work. Two or three people at work
-- together all get the same order, so these are never added up over the team.
create function nohut_private.online_during_work(p_restaurant uuid, p_employee bigint, p_from date, p_to date) returns jsonb
language sql stable security definer set search_path = '' as $$
  with o as (
    select x.channel, count(*) as n, sum(coalesce(x.total_kurus, 0)) as cents
      from nohut_private.orders x
     where x.restaurant_id = p_restaurant and x.deleted_at is null and not x.cancelled and x.status = 'Delivered'
       and x.channel in ('trendyol', 'yemeksepeti', 'migros') and x.business_day between p_from and p_to
       and exists (select 1 from nohut_private.shifts s
             join nohut_private.employee_source_ids i on i.restaurant_id = s.restaurant_id and i.employee_id = s.employee_id
            where s.restaurant_id = p_restaurant and i.local_id = p_employee and not s.voided
              and x.opened_at >= s.started_at and x.opened_at <= coalesce(s.ended_at, now()))
     group by x.channel)
  select jsonb_build_object('online', jsonb_build_object('orders', coalesce(sum(o.n), 0), 'cents', coalesce(sum(o.cents), 0),
    'channels', coalesce(jsonb_agg(jsonb_build_object('source',
      case o.channel when 'trendyol' then 'Trendyol Go' when 'yemeksepeti' then 'Yemeksepeti' else 'Migros Yemek' end,
      'orders', o.n, 'cents', o.cents) order by o.channel = 'trendyol' desc, o.channel desc), '[]'::jsonb))) from o
$$;
do $$
declare f text; g text;
begin
  f := pg_get_functiondef('public.nohut_personal_performance_view(uuid, text, bigint, text)'::regprocedure);
  g := replace(f, '''performance'', jsonb_build_object(',
    '''performance'', nohut_private.online_during_work(u.restaurant_id, u.pos_employee_id, snap.from_day, snap.to_day) || jsonb_build_object(');
  if g = f then raise exception 'personal_performance_view: anchor not found'; end if;
  execute g;
  f := pg_get_functiondef('public.nohut_team_performance_view(uuid, text, bigint, text)'::regprocedure);
  g := replace(f, '''people'', snap.people,', '''people'', (select coalesce(jsonb_agg(x.p || nohut_private.online_during_work(
        snap.restaurant_id, (x.p->>''employeeId'')::bigint, snap.from_day, snap.to_day) order by x.n), ''[]''::jsonb)
        from jsonb_array_elements(snap.people) with ordinality x(p, n)),');
  if g = f then raise exception 'team_performance_view: anchor not found'; end if;
  execute g;
end $$;

-- ----------------------------------------------------- correct one's own name
alter table nohut_private.commands drop constraint commands_check;
alter table nohut_private.commands add constraint commands_check check (
  expires_at > issued_at and expires_at <= issued_at +
    case when envelope->>'action_type' in ('work_save', 'work_void', 'plan_save', 'plan_cancel', 'plan_copy_week', 'week_submit', 'profile_name', 'pay_received')
      then interval '7 days' else interval '15 minutes' end);
create or replace function nohut_private.waits_for_pos(p_action text) returns boolean
language sql immutable parallel safe set search_path = '' as $$
  select coalesce(p_action in ('work_save', 'work_void', 'plan_save', 'plan_cancel', 'plan_copy_week', 'week_submit', 'profile_name', 'pay_received'), false)
$$;
do $mig$
declare def text; n int; patch record;
begin
  for patch in select * from (values
    ('nohut_private.enqueue_command(uuid,uuid,uuid,text,bigint,uuid,text,text)',
     E'    when ''google_review_reply'' then ''reviews.reply''\n',
     E'    when ''google_review_reply'' then ''reviews.reply''\n    when ''profile_name'' then ''shifts.self''\n    when ''pay_received'' then ''shifts.self''\n'),
    ('nohut_private.validate_command_payload(text,jsonb)',
     E'  elsif p_action = ''google_review_reply'' then\n',
     E'  elsif p_action = ''profile_name'' then\n    required_fields := ''{"name":"string"}'';\n    if length(btrim(coalesce(p->>''name'', ''''))) not between 2 and 60 or p->>''name'' ~ ''[[:cntrl:]]'' then\n      raise exception ''invalid name'' using errcode = ''22023'';\n    end if;\n  elsif p_action = ''pay_received'' then\n    required_fields := ''{"weekStart":"string","paidOn":"string","method":"string","kind":"string","amountCents":"integer"}'';\n    optional_fields := ''{"note":"string","expectedPaidCents":"nullable_integer"}'';\n    if p->>''method'' is null or p->>''method'' not in (''Nakit'', ''Havale/EFT'') or p->>''kind'' is null or p->>''kind'' not in (''Ödeme'', ''Avans'')\n      or jsonb_typeof(p->''amountCents'') is distinct from ''number'' or (p->>''amountCents'')::numeric not between 1 and 10000000\n      or coalesce(p->>''weekStart'', '''') !~ ''^[0-9]{4}-[0-9]{2}-[0-9]{2}$'' or coalesce(p->>''paidOn'', '''') !~ ''^[0-9]{4}-[0-9]{2}-[0-9]{2}$''\n      or length(coalesce(p->>''note'', '''')) > 200 then\n      raise exception ''invalid received payment'' using errcode = ''22023'';\n    end if;\n    perform (p->>''weekStart'')::date, (p->>''paidOn'')::date;\n  elsif p_action = ''google_review_reply'' then\n')
  ) v(fn, anchor, replacement)
  loop
    def := pg_get_functiondef(patch.fn::regprocedure);
    n := (length(def) - length(replace(def, patch.anchor, ''))) / length(patch.anchor);
    if n <> 1 then raise exception 'anchor for % found % times', patch.fn, n; end if;
    execute replace(def, patch.anchor, patch.replacement);
  end loop;
end $mig$;

-- ------------------------------------------------------------------- grants
revoke all on function nohut_private.tl(bigint), nohut_private.hours_text(integer), nohut_private.day_text(date),
  nohut_private.notify_app(uuid, text, text, text, text, text[], bigint, text, text, timestamptz),
  nohut_private.staff_reminders(timestamptz), nohut_private.claim_json(nohut_private.staff_claims),
  nohut_private.platform_cut(uuid, text, text), nohut_private.service_stats(uuid, date, date),
  nohut_private.online_during_work(uuid, bigint, date, date),
  public.nohut_staff_money_view(uuid, text, bigint),
  public.nohut_staff_claim_save(uuid, text, bigint, uuid, text, date, bigint, text, text),
  public.nohut_staff_claim_decide(uuid, text, bigint, uuid, text, text),
  public.nohut_owner_orders_view(uuid, text, bigint, date, date) from public, anon, authenticated, service_role;
grant execute on function public.nohut_staff_money_view(uuid, text, bigint),
  public.nohut_staff_claim_save(uuid, text, bigint, uuid, text, date, bigint, text, text),
  public.nohut_staff_claim_decide(uuid, text, bigint, uuid, text, text),
  public.nohut_owner_orders_view(uuid, text, bigint, date, date) to authenticated;

-- Every minute on Supabase; plain Postgres (CI) has no pg_cron.
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('nohut-staff-reminders', '* * * * *', 'select nohut_private.staff_reminders()');
  end if;
end $$;
