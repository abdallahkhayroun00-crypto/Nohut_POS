-- REVIEW ONLY #111: Google Authenticator is retained solely for PIN reset.
-- Separate persistent recovery attempt budget, independent of routine PIN.
-- Only the server broker can reserve, before requesting a provider challenge.
create table nohut_private.owner_totp_recovery_budget (
  user_id uuid primary key references nohut_private.app_users(user_id),
  window_start timestamptz not null,
  attempts integer not null check(attempts between 0 and 5)
);
create table nohut_private.owner_totp_recovery_tickets (
  ticket_id uuid primary key default gen_random_uuid(),
  user_id uuid not null references nohut_private.app_users(user_id),
  issued_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null default clock_timestamp()+interval '120 seconds',
  used_session_id uuid unique
);
do $$
declare t text;
begin
  foreach t in array array['owner_totp_recovery_budget','owner_totp_recovery_tickets'] loop
    execute format('alter table nohut_private.%I enable row level security',t);
    execute format('alter table nohut_private.%I force row level security',t);
    execute format('create policy recovery_owner on nohut_private.%I for all to %I using(true) with check(true)',t,current_user);
    execute format('revoke all on nohut_private.%I from public,anon,authenticated,service_role',t);
  end loop;
end $$;

create function public.nohut_begin_owner_totp_recovery(p_owner_id uuid)
returns uuid language plpgsql volatile security definer set search_path='' as $$
declare ts timestamptz; t uuid;
begin
  perform 1 from nohut_private.app_users where user_id=p_owner_id and active and is_owner for update;
  if not found then return null; end if;
  ts:=clock_timestamp();
  insert into nohut_private.owner_totp_recovery_budget values(p_owner_id,ts,0)
    on conflict(user_id) do nothing;
  update nohut_private.owner_totp_recovery_budget set window_start=ts,attempts=0
    where user_id=p_owner_id and window_start+interval '15 minutes'<=ts;
  update nohut_private.owner_totp_recovery_budget set attempts=attempts+1
    where user_id=p_owner_id and attempts<5;
  if not found then return null; end if;
  insert into nohut_private.owner_totp_recovery_tickets(user_id) values(p_owner_id) returning ticket_id into t;
  return t;
end $$;
revoke all on function public.nohut_begin_owner_totp_recovery(uuid) from public,anon,authenticated,service_role;
grant execute on function public.nohut_begin_owner_totp_recovery(uuid) to service_role;

-- Called with the genuine provider-verified AAL2 JWT, NOT a service token.
-- The fresh TOTP method must be stamped after the reserved attempt. A
-- ticket is never returned to the browser. No raw PIN or TOTP stored.
-- The broker derives the keyed PIN candidate only after strong PIN checks.
create function public.nohut_finish_owner_totp_recovery(p_ticket_id uuid,p_new_candidate text)
returns text language plpgsql volatile security definer set search_path='' as $$
declare
  uid uuid:=auth.uid();
  sid uuid:=public.nohut_jwt_claim('session_id')::uuid;
  u nohut_private.app_users;
  t nohut_private.owner_totp_recovery_tickets;
  jwt jsonb:=coalesce(nullif(current_setting('request.jwt.claims',true),'')::jsonb,'{}'::jsonb);
  stamp bigint;
  ts timestamptz;
begin
  if uid is null or sid is null or public.nohut_jwt_claim('aal') is distinct from 'aal2'
     or p_new_candidate is null or p_new_candidate !~ '^[0-9a-f]{64}$' then return 'refused'; end if;
  select * into u from nohut_private.app_users where user_id=uid and active and is_owner for update;
  if not found then return 'refused'; end if;
  select * into t from nohut_private.owner_totp_recovery_tickets where ticket_id=p_ticket_id for update;
  ts:=clock_timestamp();
  if not found or t.user_id<>uid or t.used_session_id is not null or t.expires_at<=ts
     or exists(select 1 from nohut_private.owner_totp_recovery_tickets where used_session_id=sid)
     then return 'refused'; end if;
  select max((a->>'timestamp')::bigint) into stamp from
    jsonb_array_elements(case when jsonb_typeof(jwt->'amr')='array' then jwt->'amr' else '[]'::jsonb end) a
    where a->>'method'='totp' and a->>'timestamp'~'^[0-9]{1,12}$';
  if stamp is null or stamp<floor(extract(epoch from t.issued_at))
     or stamp>floor(extract(epoch from ts))+5 then return 'refused'; end if;
  -- Preserve identity and legacy factors; old account PIN and app sessions
  -- cannot be used after reset. Do not modify Windows or staff records.
  insert into nohut_private.owner_pin_entry_credentials(user_id,verifier,provisioned_at)
    values(uid,extensions.crypt(p_new_candidate,extensions.gen_salt('bf',10)),ts)
    on conflict(user_id) do update set verifier=excluded.verifier,provisioned_at=excluded.provisioned_at;
  update nohut_private.owner_pin_enrollment_tickets set expires_at=least(expires_at,ts)
    where user_id=uid and consumed_at is null;
  update nohut_private.sessions s set revoked_at=ts
    where s.user_id=uid and s.revoked_at is null and exists(
      select 1 from nohut_private.devices d where d.device_id=s.device_id and d.client='yonetici');
  update nohut_private.devices set pin_verifier=null,pin_failed_count=0
    where user_id=uid and client='yonetici';
  delete from nohut_private.owner_pin_entry_budget where user_id=uid;
  update nohut_private.owner_totp_recovery_tickets set used_session_id=sid where ticket_id=p_ticket_id;
  -- Invalidate parallel reserved recovery attempts after a successful reset.
  update nohut_private.owner_totp_recovery_tickets set expires_at=least(expires_at,ts)
    where user_id=uid and used_session_id is null;
  insert into nohut_private.security_audit(restaurant_id,actor_user_id,action,detail)
    values(u.restaurant_id,uid,'owner_pin_entry.totp_reset','{}'::jsonb);
  return 'recovered';
end $$;
revoke all on function public.nohut_finish_owner_totp_recovery(uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.nohut_finish_owner_totp_recovery(uuid,text) to authenticated;
