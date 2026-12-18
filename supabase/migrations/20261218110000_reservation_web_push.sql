-- Web Push for website reservations (owner 2026-12-18). Subscriptions are
-- tied to one booking and removed with it; a status change queues one
-- message per subscription, sent by the reservation-push function.
create table nohut_private.reservation_push_subs(
  id bigserial primary key,
  request_id uuid not null references nohut_private.reservation_inbox(id) on delete cascade,
  endpoint text not null unique check (endpoint ~ '^https://' and length(endpoint) <= 800),
  p256dh text not null check (length(p256dh) <= 200),
  auth text not null check (length(auth) <= 100),
  created_at timestamptz not null default now());
create table nohut_private.reservation_push_outbox(
  id bigserial primary key,
  request_id uuid not null references nohut_private.reservation_inbox(id) on delete cascade,
  state text not null,
  decision text,
  created_at timestamptz not null default now(),
  claimed_at timestamptz);
alter table nohut_private.reservation_push_subs enable row level security;
alter table nohut_private.reservation_push_subs force row level security;
alter table nohut_private.reservation_push_outbox enable row level security;
alter table nohut_private.reservation_push_outbox force row level security;
revoke all on nohut_private.reservation_push_subs, nohut_private.reservation_push_outbox from public, anon, authenticated, service_role;

create function nohut_private.reservation_push_queue() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (new.state is distinct from old.state or new.decision is distinct from old.decision)
     and exists (select from nohut_private.reservation_push_subs s where s.request_id = new.id) then
    insert into nohut_private.reservation_push_outbox(request_id, state, decision)
    values (new.id, new.state, case when new.decision is distinct from old.decision then new.decision end);
  end if;
  return new;
end $$;
create trigger reservation_push_queue after update on nohut_private.reservation_inbox
  for each row execute function nohut_private.reservation_push_queue();

-- From the page (through the function): ticket token hash, or reference + phone.
create function public.nohut_reservation_push_subscribe(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare rid uuid;
begin
  if p ? 'hash' then
    select id into rid from nohut_private.reservation_inbox where token_hash = p->>'hash';
  else
    select id into rid from nohut_private.reservation_inbox
     where upper(left(id::text, 8)) = p->>'ref' and phone = p->>'phone' and starts_at > now() - interval '1 day';
  end if;
  if rid is null then return jsonb_build_object('status', 'lookup'); end if;
  if (select count(*) from nohut_private.reservation_push_subs where request_id = rid) >= 5 then
    return jsonb_build_object('status', 'limit');
  end if;
  insert into nohut_private.reservation_push_subs(request_id, endpoint, p256dh, auth)
  values (rid, p->>'endpoint', p->>'p256dh', p->>'auth')
  on conflict (endpoint) do update set request_id = excluded.request_id, p256dh = excluded.p256dh, auth = excluded.auth;
  return jsonb_build_object('status', 'ok');
end $$;

-- From the function on behalf of the Windows agent: claim queued messages.
create function public.nohut_agent_reservation_push_claim(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare ag nohut_private.windows_agents; out jsonb;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  with c as (
    update nohut_private.reservation_push_outbox o set claimed_at = now()
     where o.id in (select id from nohut_private.reservation_push_outbox
                     where claimed_at is null order by id limit 50 for update skip locked)
     returning o.*)
  select coalesce(jsonb_agg(jsonb_build_object(
      'reference', upper(left(r.id::text, 8)), 'slot', r.starts_at, 'party', r.party,
      'state', c.state, 'decision', c.decision, 'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]')
    into out
    from c join nohut_private.reservation_inbox r on r.id = c.request_id
           join nohut_private.reservation_push_subs s on s.request_id = c.request_id;
  delete from nohut_private.reservation_push_outbox where claimed_at < now() - interval '7 days';
  return jsonb_build_object('messages', out);
end $$;

create function public.nohut_reservation_push_gone(p_endpoints jsonb) returns void
language sql security definer set search_path = '' as $$
  delete from nohut_private.reservation_push_subs
   where endpoint in (select jsonb_array_elements_text(p_endpoints));
$$;

revoke all on function public.nohut_reservation_push_subscribe(jsonb), public.nohut_agent_reservation_push_claim(text),
  public.nohut_reservation_push_gone(jsonb) from public, anon, authenticated;
grant execute on function public.nohut_reservation_push_subscribe(jsonb), public.nohut_agent_reservation_push_claim(text),
  public.nohut_reservation_push_gone(jsonb) to service_role;

-- VAPID key pair for Web Push, stored in Supabase Vault (values inserted
-- once by the operator, never in the repo):
--   select vault.create_secret('<public>', 'nohut_vapid_public');
--   select vault.create_secret('<private>', 'nohut_vapid_private');
-- plpgsql so the body is only resolved when called (CI Postgres has no Vault).
create function public.nohut_reservation_push_keys() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  return jsonb_build_object(
    'public', (select decrypted_secret from vault.decrypted_secrets where name = 'nohut_vapid_public'),
    'private', (select decrypted_secret from vault.decrypted_secrets where name = 'nohut_vapid_private'));
end $$;
revoke all on function public.nohut_reservation_push_keys() from public, anon, authenticated;
grant execute on function public.nohut_reservation_push_keys() to service_role;
