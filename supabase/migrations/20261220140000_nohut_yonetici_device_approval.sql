-- Owner 2026-12-20: a Yönetici (and the owner) on a NEW phone or browser
-- needs "Onayla" on the Nohut POS, then types the 6-digit code the POS shows.
-- Phones can no longer approve Yönetici access. No password, no TOTP form:
-- username + 5-digit PIN, POS approval, POS code.
--
-- The same request also lets a Yönetici (or the owner, whose cloud account
-- never had a PIN) choose a new PIN: after the POS approval and the code, the
-- PIN typed on the phone becomes the account's sign-in PIN.
--
-- Additive: one new table, new functions; register_device, link_pending,
-- link_decide and nohut_decide_link are patched from their LIVE definitions by
-- exact anchors. Existing devices stay trusted. No data row is deleted.

create table nohut_private.cloud_device_approvals (
  request_id uuid primary key default extensions.gen_random_uuid(),
  restaurant_id uuid not null references nohut_private.restaurants(restaurant_id),
  user_id uuid not null,
  username text not null,
  device_id uuid not null,
  client text not null check (client in ('personel', 'yonetici')),
  device_label text not null default '',
  kind text not null check (kind in ('device', 'pin_reset')),
  -- bcrypt of the PIN-derived password the phone typed (never the PIN).
  password_hash text not null,
  state text not null default 'pending' check (state in ('pending', 'approved', 'rejected', 'confirmed', 'expired')),
  code_hash text,
  code_expires_at timestamptz,
  code_attempts integer not null default 0,
  requested_at timestamptz not null default now(),
  decided_at timestamptz,
  decided_by text,
  confirmed_at timestamptz
);
create unique index cloud_device_approvals_open on nohut_private.cloud_device_approvals(user_id, device_id)
  where state in ('pending', 'approved');
create index cloud_device_approvals_pending on nohut_private.cloud_device_approvals(restaurant_id, requested_at)
  where state = 'pending';
alter table nohut_private.cloud_device_approvals enable row level security;
alter table nohut_private.cloud_device_approvals force row level security;
revoke all on nohut_private.cloud_device_approvals from public, anon, authenticated, service_role;

-- Who needs a POS approval for a new device.
create function nohut_private.device_approval_required(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select a.is_owner or a.role_template = 'Yönetici'
                     from nohut_private.app_users a where a.user_id = p_user_id), false)
$$;
revoke all on function nohut_private.device_approval_required(uuid) from public, anon, authenticated;

-- Phone (no session needed): ask the POS for this device. p_password is the
-- value the BFF derives from username + PIN (43 chars base64url).
-- Answers: trusted | not_required | pending | code_required | rejected |
-- unknown | invalid | too_many_attempts.
create function public.nohut_device_request(p_username text, p_device_id uuid, p_client text,
    p_label text, p_password text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  uname text := lower(btrim(coalesce(p_username, '')));
  a nohut_private.app_users;
  current_hash text;
  k text;
  r nohut_private.cloud_device_approvals;
begin
  if uname !~ '^[a-z0-9][a-z0-9._-]{2,31}$' or p_device_id is null
     or coalesce(p_password, '') !~ '^[A-Za-z0-9_-]{43}$' or p_client not in ('personel', 'yonetici') then
    return jsonb_build_object('status', 'invalid');
  end if;
  select * into a from nohut_private.app_users where lower(username) = uname and active;
  if not found then return jsonb_build_object('status', 'unknown'); end if;
  if not nohut_private.device_approval_required(a.user_id) then
    return jsonb_build_object('status', 'not_required');
  end if;
  select u.encrypted_password into current_hash from auth.users u where u.id = a.user_id;
  k := case when current_hash is not null and current_hash <> ''
              and extensions.crypt(p_password, current_hash) = current_hash then 'device' else 'pin_reset' end;
  if k = 'device' and exists (select 1 from nohut_private.devices d
       where d.device_id = p_device_id and d.user_id = a.user_id and d.revoked_at is null) then
    return jsonb_build_object('status', 'trusted');
  end if;
  select * into r from nohut_private.cloud_device_approvals
   where user_id = a.user_id and device_id = p_device_id
   order by requested_at desc limit 1 for update;
  if found then
    if r.state = 'approved' and r.code_expires_at > now() then
      return jsonb_build_object('status', 'code_required');
    end if;
    if r.state = 'pending' then
      update nohut_private.cloud_device_approvals
         set kind = k, password_hash = extensions.crypt(p_password, extensions.gen_salt('bf', 10)),
             device_label = left(coalesce(p_label, ''), 60), client = p_client
       where request_id = r.request_id;
      return jsonb_build_object('status', 'pending');
    end if;
    if r.state = 'rejected' and r.decided_at > now() - interval '2 minutes' then
      return jsonb_build_object('status', 'rejected');
    end if;
    if r.state = 'approved' then
      update nohut_private.cloud_device_approvals set state = 'expired' where request_id = r.request_id;
    end if;
  end if;
  if (select count(*) from nohut_private.cloud_device_approvals
       where restaurant_id = a.restaurant_id and state = 'pending') >= 30
     or (select count(*) from nohut_private.cloud_device_approvals
       where user_id = a.user_id and requested_at > now() - interval '1 hour') >= 10 then
    return jsonb_build_object('status', 'too_many_attempts');
  end if;
  insert into nohut_private.cloud_device_approvals(restaurant_id, user_id, username, device_id, client,
      device_label, kind, password_hash)
  values (a.restaurant_id, a.user_id, a.username, p_device_id, p_client, left(coalesce(p_label, ''), 60), k,
      extensions.crypt(p_password, extensions.gen_salt('bf', 10)));
  insert into nohut_private.security_audit(restaurant_id, action, target_user_id, detail)
  values (a.restaurant_id, 'cloud_device.requested', a.user_id,
          jsonb_build_object('username', a.username, 'client', p_client, 'kind', k));
  return jsonb_build_object('status', 'pending');
end $$;
revoke all on function public.nohut_device_request(text, uuid, text, text, text) from public;
grant execute on function public.nohut_device_request(text, uuid, text, text, text) to anon, authenticated;

-- Phone polls its request; only the phone that typed the PIN can (the same
-- derived password). With the POS code it confirms the device; a pin_reset
-- then makes that PIN the account's sign-in PIN.
-- Answers: pending | code_required | wrong_code | confirmed | rejected | expired | not_found.
create function public.nohut_device_request_status(p_username text, p_device_id uuid, p_password text,
    p_code text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  uname text := lower(btrim(coalesce(p_username, '')));
  r nohut_private.cloud_device_approvals;
begin
  if uname !~ '^[a-z0-9][a-z0-9._-]{2,31}$' or p_device_id is null
     or coalesce(p_password, '') !~ '^[A-Za-z0-9_-]{43}$' then
    return jsonb_build_object('status', 'not_found');
  end if;
  select * into r from nohut_private.cloud_device_approvals
   where lower(username) = uname and device_id = p_device_id
   order by requested_at desc limit 1 for update;
  if not found or extensions.crypt(p_password, r.password_hash) <> r.password_hash then
    return jsonb_build_object('status', 'not_found');
  end if;
  if r.state in ('pending', 'rejected', 'expired', 'confirmed') then
    return jsonb_build_object('status', r.state);
  end if;
  -- approved: the code shown on the POS is needed.
  if r.code_expires_at <= now() or r.code_attempts >= 5 then
    update nohut_private.cloud_device_approvals set state = 'expired' where request_id = r.request_id;
    return jsonb_build_object('status', 'expired');
  end if;
  if coalesce(p_code, '') = '' then return jsonb_build_object('status', 'code_required'); end if;
  if p_code !~ '^[0-9]{6}$' or extensions.crypt(p_code, r.code_hash) <> r.code_hash then
    update nohut_private.cloud_device_approvals set code_attempts = code_attempts + 1 where request_id = r.request_id;
    return jsonb_build_object('status', case when r.code_attempts + 1 >= 5 then 'expired' else 'wrong_code' end);
  end if;
  update nohut_private.cloud_device_approvals
     set state = 'confirmed', confirmed_at = now(), code_hash = null
   where request_id = r.request_id;
  if r.kind = 'pin_reset' then
    update auth.users set encrypted_password = r.password_hash, updated_at = now() where id = r.user_id;
  end if;
  insert into nohut_private.security_audit(restaurant_id, action, target_user_id, detail)
  values (r.restaurant_id, 'cloud_device.confirmed', r.user_id,
          jsonb_build_object('username', r.username, 'kind', r.kind));
  return jsonb_build_object('status', 'confirmed');
end $$;
revoke all on function public.nohut_device_request_status(text, uuid, text, text) from public;
grant execute on function public.nohut_device_request_status(text, uuid, text, text) to anon, authenticated;

do $mig$
declare
  def text;
  n int;
  patch record;
begin
  for patch in
    select * from (values
      -- A new phone/browser of a Yönetici / the owner is enrolled only after
      -- the POS approval and the code. This is the only enrollment entry for
      -- phones; an MFA (aal2) owner session keeps working as before, Windows
      -- enrollment and owner-issued activation codes have their own approval.
      ('public.nohut_register_device(uuid,text,text)',
       '  perform nohut_private.enroll_device(auth.uid(), p_device_id,',
       '  if nohut_private.device_approval_required(auth.uid())
     and coalesce(public.nohut_jwt_claim(''aal''), '''') <> ''aal2''
     and not exists (select 1 from nohut_private.devices d where d.device_id = p_device_id and d.user_id = auth.uid())
     and not exists (select 1 from nohut_private.cloud_device_approvals x
                      where x.user_id = auth.uid() and x.device_id = p_device_id and x.state = ''confirmed'') then
    raise exception ''device_approval_required'' using errcode = ''42501'';
  end if;
  perform nohut_private.enroll_device(auth.uid(), p_device_id,'),
      -- The POS list shows device approvals next to new accounts.
      ('nohut_private.link_pending(uuid)',
       E'select coalesce(jsonb_agg(jsonb_build_object(\n      ''requestId'', r.request_id, ''username'', r.username, ''client'', r.client,\n      ''role'', case r.client when ''yonetici'' then ''Yönetici'' else ''Personel'' end,\n      ''label'', r.device_label, ''requestedAt'', r.requested_at) order by r.requested_at), ''[]''::jsonb)\n    from nohut_private.cloud_link_requests r\n   where r.restaurant_id = p_restaurant_id and r.state = ''pending''',
       E'select coalesce(jsonb_agg(x.j order by x.at), ''[]''::jsonb) from (\n  select r.requested_at as at, jsonb_build_object(\n      ''requestId'', r.request_id, ''username'', r.username, ''client'', r.client, ''kind'', ''account'',\n      ''role'', case r.client when ''yonetici'' then ''Yönetici'' else ''Personel'' end,\n      ''label'', r.device_label, ''requestedAt'', r.requested_at) as j\n    from nohut_private.cloud_link_requests r\n   where r.restaurant_id = p_restaurant_id and r.state = ''pending''\n  union all\n  select d.requested_at, jsonb_build_object(\n      ''requestId'', d.request_id, ''username'', d.username, ''client'', d.client, ''kind'', d.kind,\n      ''role'', ''Yönetici'', ''label'', d.device_label, ''requestedAt'', d.requested_at)\n    from nohut_private.cloud_device_approvals d\n   where d.restaurant_id = p_restaurant_id and d.state = ''pending'') x'),
      -- Device approvals: POS only; the approval returns the one-time code.
      ('nohut_private.link_decide(uuid,uuid,boolean,text,integer,text,uuid)',
       E'begin\n  select * into r from nohut_private.cloud_link_requests',
       E'begin\n  if exists (select 1 from nohut_private.cloud_device_approvals x\n             where x.request_id = p_request_id and x.restaurant_id = p_restaurant_id) then\n    return nohut_private.device_decide(p_restaurant_id, p_request_id, p_approve, p_actor, p_actor_user);\n  end if;\n  select * into r from nohut_private.cloud_link_requests'),
      -- Phones may no longer give Yönetici access (owner: only the POS).
      ('public.nohut_decide_link(uuid,text,uuid,boolean,text)',
       E'if coalesce(p_approve, false) and role_t = ''Yönetici''\n     and not (u.is_owner or u.role_template = ''Yönetici'') then\n    return jsonb_build_object(''status'', ''forbidden'');',
       E'if coalesce(p_approve, false) and role_t = ''Yönetici'' then\n    return jsonb_build_object(''status'', ''pos_only'');'),
      ('public.nohut_decide_link(uuid,text,uuid,boolean,text)',
       E'select * into r from nohut_private.cloud_link_requests where request_id = p_request_id and restaurant_id = u.restaurant_id;\n  if not found then return jsonb_build_object(''status'', ''not_found''); end if;',
       E'if exists (select 1 from nohut_private.cloud_device_approvals x\n             where x.request_id = p_request_id and x.restaurant_id = u.restaurant_id) then\n    return jsonb_build_object(''status'', ''pos_only'');\n  end if;\n  select * into r from nohut_private.cloud_link_requests where request_id = p_request_id and restaurant_id = u.restaurant_id;\n  if not found then return jsonb_build_object(''status'', ''not_found''); end if;')
    ) v(fn, anchor, replacement)
  loop
    def := pg_get_functiondef(patch.fn::regprocedure);
    n := (length(def) - length(replace(def, patch.anchor, ''))) / length(patch.anchor);
    if n <> 1 then
      raise exception 'anchor for % found % times: %', patch.fn, n, patch.anchor;
    end if;
    execute replace(def, patch.anchor, patch.replacement);
  end loop;
end
$mig$;

-- POS decision on a device approval. Only the Windows agent may approve.
create function nohut_private.device_decide(p_restaurant_id uuid, p_request_id uuid, p_approve boolean,
    p_actor text, p_actor_user uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  r nohut_private.cloud_device_approvals;
  code text;
begin
  if p_actor is distinct from 'windows' then return jsonb_build_object('status', 'pos_only'); end if;
  select * into r from nohut_private.cloud_device_approvals
   where request_id = p_request_id and restaurant_id = p_restaurant_id for update;
  if not found then return jsonb_build_object('status', 'not_found'); end if;
  if r.state <> 'pending' then return jsonb_build_object('status', r.state); end if;
  if not coalesce(p_approve, false) then
    update nohut_private.cloud_device_approvals set state = 'rejected', decided_at = now(), decided_by = p_actor
     where request_id = r.request_id;
    insert into nohut_private.security_audit(restaurant_id, actor_user_id, action, target_user_id, detail)
    values (p_restaurant_id, p_actor_user, 'cloud_device.rejected', r.user_id, jsonb_build_object('username', r.username));
    return jsonb_build_object('status', 'rejected');
  end if;
  code := lpad(((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 1000000)::text, 6, '0');
  update nohut_private.cloud_device_approvals
     set state = 'approved', decided_at = now(), decided_by = p_actor,
         code_hash = extensions.crypt(code, extensions.gen_salt('bf', 8)),
         code_expires_at = now() + interval '10 minutes', code_attempts = 0
   where request_id = r.request_id;
  insert into nohut_private.security_audit(restaurant_id, actor_user_id, action, target_user_id, detail)
  values (p_restaurant_id, p_actor_user, 'cloud_device.approved', r.user_id,
          jsonb_build_object('username', r.username, 'kind', r.kind));
  -- The code is returned once, to the POS screen only; the table keeps a hash.
  return jsonb_build_object('status', 'approved', 'username', r.username, 'kind', r.kind, 'code', code);
end $$;
revoke all on function nohut_private.device_decide(uuid, uuid, boolean, text, uuid) from public, anon, authenticated;
