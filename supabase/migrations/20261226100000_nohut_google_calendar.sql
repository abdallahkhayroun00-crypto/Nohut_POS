-- Vardiya in each person's own Google Calendar, both ways (owner 2026-12-26).
-- The google-calendar function (server side) reads and writes one calendar
-- named "Nohut" that it made itself; the scope calendar.app.created shows it
-- no other calendar. Only planned Vardiya, never hours worked or pay.
-- A change made in Google becomes the person's own plan_save / plan_cancel
-- command: the same checks, the same queue, applied by Nohut POS.
-- New tables and functions only; no existing data or function changes.

create table nohut_private.gcal_links (
  user_id uuid primary key references nohut_private.app_users,
  state text not null check (state in ('on', 'reconnect', 'calendar_gone', 'leaving', 'off')),
  calendar_id text check (length(calendar_id) between 1 and 300),
  -- Useless without the client secret, which only the function has.
  refresh_token text check (length(refresh_token) between 1 and 2000),
  linked_at timestamptz not null default now(),
  synced_at timestamptz,
  busy_until timestamptz,
  problems jsonb not null default '[]'::jsonb check (jsonb_typeof(problems) = 'array'),
  error text check (length(error) <= 80),
  check (state <> 'on' or (calendar_id is not null and refresh_token is not null)),
  check (state <> 'off' or refresh_token is null)
);
-- What both sides looked like when they last agreed. fp null: agree again,
-- and the plan in Nohut is the one that counts.
create table nohut_private.gcal_events (
  user_id uuid not null references nohut_private.gcal_links on delete cascade,
  plan_id text not null check (length(plan_id) between 1 and 160),
  event_id text not null check (length(event_id) between 1 and 1024),
  fp text check (length(fp) <= 400),
  primary key (user_id, plan_id),
  unique (user_id, event_id)
);
-- One-time ticket between the phone and Google's page.
create table nohut_private.gcal_states (
  state_sha256 text primary key,
  user_id uuid not null references nohut_private.app_users,
  created_at timestamptz not null default now()
);
create table nohut_private.gcal_key (
  one boolean primary key default true check (one),
  key text not null default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')
);
insert into nohut_private.gcal_key default values;
do $$ declare t text; begin
  foreach t in array array['gcal_links', 'gcal_events', 'gcal_states', 'gcal_key'] loop
    execute format('alter table nohut_private.%I enable row level security', t);
    execute format('alter table nohut_private.%I force row level security', t);
    execute format('create policy gcal_owner on nohut_private.%I for all to %I using (true) with check (true)', t, current_user);
    execute format('revoke all on nohut_private.%I from public, anon, authenticated, service_role', t);
  end loop;
end $$;

-- ---------------------------------------------------------------- the phone

create function nohut_private.gcal_caller(p_device_id uuid, p_client text, p_permission_version bigint)
returns uuid language plpgsql stable security invoker set search_path = '' as $$
begin
  if nohut_private.authorize(auth.uid(), nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
      p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return auth.uid();
end $$;

create function public.nohut_gcal_view(p_device_id uuid, p_client text, p_permission_version bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := nohut_private.gcal_caller(p_device_id, p_client, p_permission_version);
  l nohut_private.gcal_links;
begin
  select * into l from nohut_private.gcal_links where user_id = uid;
  return jsonb_build_object('status', 'ok',
    'state', case when l.state is null or l.state = 'leaving' then 'off' else l.state end,
    'syncedAt', to_char(l.synced_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'late', l.state = 'on' and coalesce(l.synced_at, l.linked_at) < now() - interval '10 minutes',
    'count', (select count(*) from nohut_private.gcal_events e where e.user_id = uid and e.fp >= to_char(now() at time zone 'Europe/Istanbul', 'YYYY-MM-DD')),
    -- The next ones in the calendar: date|start|end|day off.
    'next', coalesce((select jsonb_agg(split_part(x.fp, '|', 1) || '|' || split_part(x.fp, '|', 2) || '|' || split_part(x.fp, '|', 3) || '|' || split_part(x.fp, '|', 4) order by x.fp)
      from (select e.fp from nohut_private.gcal_events e
             where e.user_id = uid and e.fp >= to_char(now() at time zone 'Europe/Istanbul', 'YYYY-MM-DD') order by e.fp limit 3) x), '[]'::jsonb),
    'problems', coalesce(l.problems, '[]'::jsonb));
end $$;

create function public.nohut_gcal_start(p_device_id uuid, p_client text, p_permission_version bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := nohut_private.gcal_caller(p_device_id, p_client, p_permission_version);
  ticket text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  if not exists (select 1 from nohut_private.app_users where user_id = uid and pos_employee_id is not null) then
    return jsonb_build_object('status', 'no_employee');
  end if;
  delete from nohut_private.gcal_states where created_at < now() - interval '10 minutes' or user_id = uid;
  insert into nohut_private.gcal_states(state_sha256, user_id)
    values (encode(sha256(convert_to(ticket, 'UTF8')), 'hex'), uid);
  return jsonb_build_object('status', 'ok',
    'url', 'https://bccwdutmrkptupiwbnwf.supabase.co/functions/v1/google-calendar/go?s=' || ticket);
end $$;

-- The calendar and what is in it stay with the person; only the link ends.
create function public.nohut_gcal_leave(p_device_id uuid, p_client text, p_permission_version bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := nohut_private.gcal_caller(p_device_id, p_client, p_permission_version);
begin
  delete from nohut_private.gcal_states where user_id = uid;
  update nohut_private.gcal_links set problems = '[]', error = null, busy_until = null,
      state = case when refresh_token is null then 'off' else 'leaving' end
    where user_id = uid;
  return jsonb_build_object('status', 'ok');
end $$;

create function public.nohut_gcal_now(p_device_id uuid, p_client text, p_permission_version bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := nohut_private.gcal_caller(p_device_id, p_client, p_permission_version);
begin
  if to_regprocedure('nohut_private.gcal_tick()') is not null and exists (select 1 from nohut_private.gcal_links
      where user_id = uid and state = 'on' and busy_until is null and coalesce(synced_at, '-infinity') < now() - interval '10 seconds') then
    execute 'select nohut_private.gcal_tick()';
  end if;
  return jsonb_build_object('status', 'ok');
end $$;

-- ------------------------------------------------------------ the function

create function public.nohut_gcal_ticket(p_state text, p_use boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  h text := encode(sha256(convert_to(coalesce(p_state, ''), 'UTF8')), 'hex');
  uid uuid;
begin
  if p_use then
    delete from nohut_private.gcal_states where state_sha256 = h and created_at > now() - interval '10 minutes'
      returning user_id into uid;
  else
    select user_id into uid from nohut_private.gcal_states where state_sha256 = h and created_at > now() - interval '10 minutes';
  end if;
  if uid is null then return jsonb_build_object('status', 'unknown'); end if;
  return jsonb_build_object('status', 'ok', 'user', uid,
    'calendar', (select calendar_id from nohut_private.gcal_links where user_id = uid));
end $$;

create function public.nohut_gcal_link(p_user uuid, p_calendar text, p_refresh_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  -- Another calendar: nothing in the old one says anything about this one.
  delete from nohut_private.gcal_events e using nohut_private.gcal_links l
    where l.user_id = p_user and e.user_id = p_user and l.calendar_id is distinct from p_calendar;
  update nohut_private.gcal_events set fp = null where user_id = p_user;
  insert into nohut_private.gcal_links(user_id, state, calendar_id, refresh_token)
    values (p_user, 'on', p_calendar, p_refresh_token)
  on conflict (user_id) do update set state = 'on', calendar_id = excluded.calendar_id,
    refresh_token = excluded.refresh_token, linked_at = now(), synced_at = null, busy_until = null,
    problems = '[]', error = null;
  return jsonb_build_object('status', 'ok');
end $$;

create function nohut_private.gcal_hm(m integer) returns text language sql immutable set search_path = '' as $$
  select lpad((m / 60)::text, 2, '0') || ':' || lpad((m % 60)::text, 2, '0')
$$;

-- Everybody whose turn it is, with their plans from today on, cancelled ones
-- too, and the writes Nohut POS or the cloud copy does not have yet.
create function public.nohut_gcal_begin(p_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  today date := (now() at time zone 'Europe/Istanbul')::date;
  out_links jsonb;
begin
  if not exists (select 1 from nohut_private.gcal_key k where k.key = p_key) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  with mine as (
    update nohut_private.gcal_links l set busy_until = now() + interval '3 minutes'
     where l.state in ('on', 'leaving') and (l.busy_until is null or l.busy_until < now())
       and (l.state = 'leaving' or exists (select 1 from nohut_private.app_users a
              where a.user_id = l.user_id and a.active and a.pos_employee_id is not null
                and nohut_private.is_projection_snapshot_visible(a.restaurant_id)))
     returning l.*)
  select coalesce(jsonb_agg(case when m.state = 'leaving'
      then jsonb_build_object('user', m.user_id, 'state', m.state, 'refreshToken', m.refresh_token, 'busy', m.busy_until)
      else jsonb_build_object('user', m.user_id, 'state', m.state, 'refreshToken', m.refresh_token, 'busy', m.busy_until,
        'calendar', m.calendar_id, 'today', to_char(today, 'YYYY-MM-DD'),
        'map', coalesce((select jsonb_agg(jsonb_build_object('plan', e.plan_id, 'event', e.event_id, 'fp', e.fp))
            from nohut_private.gcal_events e where e.user_id = m.user_id), '[]'::jsonb),
        'plans', coalesce((select jsonb_agg(jsonb_build_object('id', p.plan_id,
              'updatedAt', to_char(p.local_updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
              'date', to_char(p.planned_day, 'YYYY-MM-DD'), 'start', nohut_private.gcal_hm(p.start_minute),
              'end', nohut_private.gcal_hm(p.end_minute), 'dayOff', p.day_off, 'note', p.note, 'cancelled', p.cancelled))
            from nohut_private.shift_plans p
           where p.restaurant_id = a.restaurant_id
             and p.employee_id in (select i.employee_id from nohut_private.employee_source_ids i
                 where i.restaurant_id = a.restaurant_id and i.local_id = a.pos_employee_id)
             and (p.planned_day >= today or exists (select 1 from nohut_private.gcal_events e
                    where e.user_id = m.user_id and e.plan_id = p.plan_id and e.fp >= to_char(today, 'YYYY-MM-DD')))), '[]'::jsonb),
        'writes', coalesce((select jsonb_agg(jsonb_build_object('requestId', c.request_id,
              'issuedAt', to_char(c.issued_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'), 'payload', c.envelope->'payload')
              order by c.issued_at)
            from nohut_private.commands c
           where c.restaurant_id = a.restaurant_id and c.issued_at > now() - interval '7 days'
             and case when c.envelope->>'action_type' in ('staff_plan_save', 'staff_plan_cancel')
                   then c.envelope->'payload'->>'employeeId' = a.pos_employee_id::text
                   else c.envelope->>'action_type' in ('plan_save', 'plan_cancel') and c.envelope->>'actor_user_id' = a.user_id::text end
             and (c.state in ('pending', 'processing') and c.expires_at > now()
               or c.state = 'confirmed' and (c.issued_at > now() - interval '10 minutes'
                    or nohut_private.not_uploaded(c.restaurant_id, c.authority_epoch, c.result)))), '[]'::jsonb),
        -- New ones from Google that Nohut POS refused.
        'failed', coalesce((select jsonb_agg(jsonb_build_object('plan', e.plan_id, 'why', left(coalesce(c.result->>'message', ''), 200)))
            from nohut_private.gcal_events e join nohut_private.commands c
              on c.restaurant_id = a.restaurant_id and e.plan_id = 'vp_' || c.request_id || '_0'
           where e.user_id = m.user_id
             and (c.state in ('rejected', 'conflict', 'expired', 'reconciliation_required') or c.state = 'pending' and c.expires_at <= now())), '[]'::jsonb)) end), '[]'::jsonb)
    into out_links
    from mine m join nohut_private.app_users a on a.user_id = m.user_id;
  return jsonb_build_object('status', 'ok', 'links', out_links);
end $$;

-- One change from Google, as the person's own command. The event is noted in
-- the same transaction, so a change can never be taken twice. It needs a
-- phone the person is signed in on; without one it waits in Google.
create function public.nohut_gcal_take(p_user uuid, p_event text, p_request uuid, p_payload jsonb, p_fp text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a nohut_private.app_users;
  s record;
  act text := p_payload->>'action';
  res text;
begin
  if act is null or act not in ('plan_save', 'plan_cancel') then
    raise exception 'unsupported action' using errcode = '42501';
  end if;
  perform 1 from nohut_private.gcal_links where user_id = p_user and state = 'on' for update;
  if not found then return jsonb_build_object('status', 'off'); end if;
  select * into a from nohut_private.app_users where user_id = p_user;
  select x.session_id, x.device_id, d.client into s
    from nohut_private.sessions x join nohut_private.devices d on d.device_id = x.device_id
   where x.user_id = p_user and nohut_private.authorize(p_user, x.session_id, x.device_id, d.client, 'shifts.self', a.permission_version) = 'ok'
   order by x.last_seen_at desc limit 1;
  if not found then return jsonb_build_object('status', 'signed_out'); end if;
  perform nohut_private.validate_command_payload(act, p_payload);
  res := nohut_private.enqueue_command(p_user, s.session_id, s.device_id, s.client, a.permission_version, p_request, act, p_payload::text);
  if act = 'plan_cancel' then
    delete from nohut_private.gcal_events where user_id = p_user and event_id = p_event;
  else
    delete from nohut_private.gcal_events where user_id = p_user and event_id = p_event;
    insert into nohut_private.gcal_events(user_id, plan_id, event_id, fp)
      values (p_user, coalesce(p_payload->>'id', 'vp_' || p_request || '_0'), p_event, p_fp)
    on conflict (user_id, plan_id) do update set event_id = excluded.event_id, fp = excluded.fp;
  end if;
  return jsonb_build_object('status', res);
end $$;

-- End of one person's turn. p_busy: a turn that lost its place writes nothing.
create function public.nohut_gcal_store(p_user uuid, p_busy timestamptz, p_result jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  st text := p_result->>'state';
begin
  if st is not null and st not in ('reconnect', 'calendar_gone', 'off') then
    raise exception 'invalid state' using errcode = '22023';
  end if;
  perform 1 from nohut_private.gcal_links where user_id = p_user and busy_until = p_busy for update;
  if not found then return jsonb_build_object('status', 'late'); end if;
  if st = 'off' then
    update nohut_private.gcal_links set state = 'off', refresh_token = null, busy_until = null where user_id = p_user;
    return jsonb_build_object('status', 'ok');
  end if;
  delete from nohut_private.gcal_events e
    where e.user_id = p_user and e.plan_id in (select jsonb_array_elements_text(coalesce(p_result->'gone', '[]')));
  insert into nohut_private.gcal_events(user_id, plan_id, event_id, fp)
    select p_user, x->>'plan', x->>'event', x->>'fp' from jsonb_array_elements(coalesce(p_result->'map', '[]')) x
  on conflict (user_id, plan_id) do update set event_id = excluded.event_id, fp = excluded.fp;
  update nohut_private.gcal_links set busy_until = null, state = coalesce(st, state),
      error = left(p_result->>'error', 80), problems = coalesce(p_result->'problems', problems),
      synced_at = case when p_result->>'error' is null and st is null then now() else synced_at end
    where user_id = p_user;
  return jsonb_build_object('status', 'ok');
end $$;

revoke all on function nohut_private.gcal_caller(uuid, text, bigint), nohut_private.gcal_hm(integer),
  public.nohut_gcal_view(uuid, text, bigint), public.nohut_gcal_start(uuid, text, bigint), public.nohut_gcal_leave(uuid, text, bigint),
  public.nohut_gcal_now(uuid, text, bigint), public.nohut_gcal_ticket(text, boolean), public.nohut_gcal_link(uuid, text, text), public.nohut_gcal_begin(text),
  public.nohut_gcal_take(uuid, text, uuid, jsonb, text), public.nohut_gcal_store(uuid, timestamptz, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.nohut_gcal_view(uuid, text, bigint), public.nohut_gcal_start(uuid, text, bigint),
  public.nohut_gcal_leave(uuid, text, bigint), public.nohut_gcal_now(uuid, text, bigint) to authenticated;
grant execute on function public.nohut_gcal_ticket(text, boolean), public.nohut_gcal_link(uuid, text, text), public.nohut_gcal_begin(text),
  public.nohut_gcal_take(uuid, text, uuid, jsonb, text), public.nohut_gcal_store(uuid, timestamptz, jsonb) to service_role;

-- Every minute on Supabase, and only while somebody is linked. Plain Postgres
-- (CI) has no pg_cron/pg_net.
do $do$
begin
  if (select count(*) from pg_available_extensions where name in ('pg_cron', 'pg_net')) = 2 then
    execute $fn$
      create function nohut_private.gcal_tick() returns void
      language sql security definer set search_path = '' as $body$
        select net.http_post(
          url := 'https://bccwdutmrkptupiwbnwf.supabase.co/functions/v1/google-calendar/sync',
          headers := jsonb_build_object('Content-Type', 'application/json',
            'x-nohut-key', (select key from nohut_private.gcal_key)),
          body := '{}'::jsonb, timeout_milliseconds := 55000)
        where exists (select 1 from nohut_private.gcal_links where state in ('on', 'leaving'));
      $body$
    $fn$;
    revoke all on function nohut_private.gcal_tick() from public, anon, authenticated, service_role;
    perform cron.schedule('nohut-google-calendar', '* * * * *', 'select nohut_private.gcal_tick()');
  end if;
end $do$;
