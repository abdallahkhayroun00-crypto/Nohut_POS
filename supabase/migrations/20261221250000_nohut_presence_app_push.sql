-- "Varım" + live notifications (owner 2026-12-21):
--  * cloud_notifications only ever received the first-sync snapshot, so phones
--    got nothing new. Nohut POS now reports new notifications as they happen.
--  * Personel are alerted only while "Varım" is on; Yönetici/Müdür always.
--  * Web Push so the installed web app is alerted when it is closed. It uses
--    the existing VAPID pair in Vault (nohut_reservation_push_keys).
-- New tables and RPCs only; no order, payment, shift or account row changes.

create table nohut_private.staff_presence (
  user_id uuid primary key references nohut_private.app_users(user_id) on delete cascade,
  on_duty boolean not null,
  changed_at timestamptz not null default now()
);
create table nohut_private.app_push_subs (
  endpoint text primary key check (length(endpoint) <= 800),
  user_id uuid not null references nohut_private.app_users(user_id) on delete cascade,
  device_id uuid not null,
  session_id uuid not null,
  client text not null check (client in ('personel', 'yonetici')),
  p256dh text not null check (length(p256dh) between 1 and 200),
  auth text not null check (length(auth) between 1 and 100),
  updated_at timestamptz not null default now()
);
create index app_push_subs_user_idx on nohut_private.app_push_subs(user_id);
create table nohut_private.app_push_outbox (
  restaurant_id uuid not null,
  notification_id text not null,
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  primary key (restaurant_id, notification_id),
  foreign key (restaurant_id, notification_id)
    references nohut_private.cloud_notifications(restaurant_id, notification_id) on delete cascade
);
do $$
declare t text;
begin
  foreach t in array array['staff_presence', 'app_push_subs', 'app_push_outbox'] loop
    execute format('alter table nohut_private.%I enable row level security', t);
    execute format('alter table nohut_private.%I force row level security', t);
    execute format('create policy %I on nohut_private.%I for all to %I using (true) with check (true)',
      t || '_owner', t, current_user);
    execute format('revoke all on table nohut_private.%I from public, anon, authenticated, service_role', t);
  end loop;
end $$;

-- Management is always alerted. Personel only while Varım is on; a forgotten
-- Varım ends by itself after 16 hours.
create function nohut_private.wants_alerts(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select u.is_owner or u.role_template <> 'Personel' or exists (
    select 1 from nohut_private.staff_presence p
     where p.user_id = u.user_id and p.on_duty and p.changed_at > now() - interval '16 hours')
  from nohut_private.app_users u where u.user_id = p_user
$$;
revoke all on function nohut_private.wants_alerts(uuid) from public, anon, authenticated, service_role;

-- p_on null = only read.
create function public.nohut_staff_presence(
  p_device_id uuid, p_client text, p_permission_version bigint, p_on boolean default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
begin
  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'menu.view', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if p_on is not null then
    insert into nohut_private.staff_presence(user_id, on_duty, changed_at) values (uid, p_on, now())
    on conflict (user_id) do update set on_duty = excluded.on_duty, changed_at = excluded.changed_at;
  end if;
  return jsonb_build_object('status', 'ok',
    'always', u.is_owner or u.role_template <> 'Personel',
    'on', nohut_private.wants_alerts(uid));
end $$;

create function public.nohut_app_push_key(p_device_id uuid, p_client text, p_permission_version bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if nohut_private.authorize(auth.uid(), nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
      p_device_id, p_client, 'menu.view', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  -- The public half only.
  return jsonb_build_object('status', 'ok', 'key', public.nohut_reservation_push_keys()->>'public');
end $$;

create function public.nohut_app_push_subscribe(
  p_device_id uuid, p_client text, p_permission_version bigint,
  p_endpoint text, p_p256dh text, p_auth text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
begin
  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'menu.view', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  -- Only the browsers' own push services: our function posts to this address.
  if p_endpoint is null or p_endpoint !~
    '^https://(fcm\.googleapis\.com|web\.push\.apple\.com|updates\.push\.services\.mozilla\.com|[a-z0-9-]+\.notify\.windows\.com)/[^\s]+$' then
    raise exception 'invalid push endpoint' using errcode = '22023';
  end if;
  insert into nohut_private.app_push_subs(endpoint, user_id, device_id, session_id, client, p256dh, auth, updated_at)
  values (p_endpoint, uid, p_device_id, sid, p_client, p_p256dh, p_auth, now())
  on conflict (endpoint) do update set user_id = excluded.user_id, device_id = excluded.device_id,
    session_id = excluded.session_id, client = excluded.client, p256dh = excluded.p256dh,
    auth = excluded.auth, updated_at = excluded.updated_at;
  -- Newest five per person.
  delete from nohut_private.app_push_subs s where s.user_id = uid and s.endpoint not in (
    select endpoint from nohut_private.app_push_subs where user_id = uid order by updated_at desc limit 5);
  return jsonb_build_object('status', 'ok');
end $$;

-- Nohut POS: new notifications as they happen. A row seen before is only
-- refreshed; a new recent one is queued once for push.
create function public.nohut_agent_report_notifications(p_token text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ag nohut_private.windows_agents;
  known text[];
  queued integer;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  if p_payload is null or jsonb_typeof(p_payload->'items') is distinct from 'array'
    or jsonb_array_length(p_payload->'items') > 100
    or jsonb_typeof(p_payload->'sourceRevision') is distinct from 'number'
    or octet_length(p_payload::text) > 524288 then
    raise exception 'invalid notifications payload' using errcode = '22023';
  end if;
  select coalesce(array_agg(n.notification_id), '{}') into known
    from nohut_private.cloud_notifications n
   where n.restaurant_id = ag.restaurant_id
     and n.notification_id in (select x->>'id' from jsonb_array_elements(p_payload->'items') x);
  perform nohut_private.apply_notifications_projection(
    ag.restaurant_id, (p_payload->>'sourceRevision')::bigint, p_payload);
  insert into nohut_private.app_push_outbox(restaurant_id, notification_id)
  select n.restaurant_id, n.notification_id from nohut_private.cloud_notifications n
   where n.restaurant_id = ag.restaurant_id
     and n.notification_id in (select x->>'id' from jsonb_array_elements(p_payload->'items') x)
     and not (n.notification_id = any(known))
     and n.created_at > now() - interval '30 minutes'
  on conflict do nothing;
  get diagnostics queued = row_count;
  return jsonb_build_object('status', 'ok', 'queued', queued);
end $$;

-- Called by the staff-push function on behalf of the agent. Each message is
-- claimed once. Session, device, role and permission are checked at send time,
-- so a signed-out or blocked phone gets nothing.
create function public.nohut_agent_app_push_claim(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ag nohut_private.windows_agents;
  messages jsonb;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  with c as (
    update nohut_private.app_push_outbox o set claimed_at = now()
     where o.restaurant_id = ag.restaurant_id and o.claimed_at is null
       and o.created_at > now() - interval '30 minutes'
     returning o.restaurant_id, o.notification_id)
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', n.notification_id, 'title', n.title, 'body', n.body, 'category', n.category,
      'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
    into messages
    from c
    join nohut_private.cloud_notifications n
      on n.restaurant_id = c.restaurant_id and n.notification_id = c.notification_id
    join nohut_private.app_users u on u.restaurant_id = n.restaurant_id
    join nohut_private.app_push_subs s on s.user_id = u.user_id
   where s.client = any(n.allowed_clients)
     and (n.recipient_employee_local_id is null or n.recipient_employee_local_id = u.pos_employee_id)
     and nohut_private.wants_alerts(u.user_id)
     and nohut_private.authorize(u.user_id, s.session_id, s.device_id, s.client,
           coalesce(n.required_permission, 'menu.view'), u.permission_version) = 'ok';
  delete from nohut_private.app_push_outbox where created_at < now() - interval '2 days';
  return jsonb_build_object('messages', messages);
end $$;

create function public.nohut_app_push_gone(p_endpoints jsonb) returns void
language sql security definer set search_path = '' as $$
  delete from nohut_private.app_push_subs
   where endpoint in (select jsonb_array_elements_text(p_endpoints));
$$;

revoke all on function public.nohut_staff_presence(uuid, text, bigint, boolean),
  public.nohut_app_push_key(uuid, text, bigint),
  public.nohut_app_push_subscribe(uuid, text, bigint, text, text, text),
  public.nohut_agent_report_notifications(text, jsonb),
  public.nohut_agent_app_push_claim(text),
  public.nohut_app_push_gone(jsonb) from public, anon, authenticated, service_role;
grant execute on function public.nohut_staff_presence(uuid, text, bigint, boolean),
  public.nohut_app_push_key(uuid, text, bigint),
  public.nohut_app_push_subscribe(uuid, text, bigint, text, text, text) to authenticated;
grant execute on function public.nohut_agent_report_notifications(text, jsonb) to anon;
grant execute on function public.nohut_agent_app_push_claim(text), public.nohut_app_push_gone(jsonb) to service_role;
