-- Owner ask 2026-12-19: a Yönetici (e.g. test-yonetici) can approve every new
-- device request from a phone or the browser app, including Yönetici ones.
-- Müdür and other roles with staff.manage still approve only non-Yönetici roles.
create or replace function public.nohut_decide_link(p_device_id uuid, p_client text, p_request_id uuid, p_approve boolean,
    p_role text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u nohut_private.app_users;
  v text;
  r nohut_private.cloud_link_requests;
  role_t text;
begin
  select * into u from nohut_private.app_users where user_id = auth.uid();
  if not found then return jsonb_build_object('status', 'unknown_user'); end if;
  v := nohut_private.authorize(auth.uid(), nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
                               p_device_id, p_client, 'staff.manage', u.permission_version);
  if v <> 'ok' then return jsonb_build_object('status', v); end if;
  select * into r from nohut_private.cloud_link_requests where request_id = p_request_id and restaurant_id = u.restaurant_id;
  if not found then return jsonb_build_object('status', 'not_found'); end if;
  role_t := coalesce(nullif(p_role, ''), case r.client when 'yonetici' then 'Yönetici' else 'Personel' end);
  if coalesce(p_approve, false) and role_t = 'Yönetici'
     and not (u.is_owner or u.role_template = 'Yönetici') then
    return jsonb_build_object('status', 'forbidden');
  end if;
  return nohut_private.link_decide(u.restaurant_id, p_request_id, p_approve, role_t, null, 'phone:' || u.username, u.user_id);
end $$;
revoke all on function public.nohut_decide_link(uuid, text, uuid, boolean, text) from public, anon;
grant execute on function public.nohut_decide_link(uuid, text, uuid, boolean, text) to authenticated;
