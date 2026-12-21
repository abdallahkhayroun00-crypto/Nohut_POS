-- Owner decision 2026-12-19: any 5-digit PIN is accepted (12345, 11111 ...).
-- The "too easy" pattern list is removed. Wrong-PIN lockout (verify_pin:
-- 5 tries) and the BFF rate limits are unchanged.
create or replace function nohut_private.set_pin(p_user_id uuid, p_device_id uuid, p_session_id uuid, p_pin text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_pin is null or p_pin !~ '^[0-9]{5}$' then
    raise exception 'weak_pin' using errcode = '22023';
  end if;
  if not exists (select 1 from nohut_private.sessions s join nohut_private.devices d using (device_id)
                 where s.session_id = p_session_id and s.user_id = p_user_id and s.device_id = p_device_id
                   and s.revoked_at is null and d.revoked_at is null) then
    raise exception 'session_revoked' using errcode = '42501';
  end if;
  update nohut_private.devices
     set pin_verifier = extensions.crypt(p_pin, extensions.gen_salt('bf', 10)), pin_failed_count = 0
   where device_id = p_device_id and user_id = p_user_id;
end $$;

revoke all on function nohut_private.set_pin(uuid, uuid, uuid, text) from public, anon, authenticated, service_role;
