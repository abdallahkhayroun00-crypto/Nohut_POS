-- The language each person chose in the phone app (owner 2026-12-22), so that
-- notifications arrive in it. One nullable column, one RPC and one more value
-- in the push claim. No order, payment, shift or account row changes.
alter table nohut_private.app_users add column app_language text
  check (app_language in ('tr', 'en', 'fr', 'ar'));

-- p_lang null = only read. A null answer means nothing was chosen yet.
create function public.nohut_app_language(
  p_device_id uuid, p_client text, p_permission_version bigint, p_lang text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  saved text;
begin
  if nohut_private.authorize(uid, nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
      p_device_id, p_client, 'menu.view', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_lang is not null and p_lang not in ('tr', 'en', 'fr', 'ar') then
    raise exception 'invalid language' using errcode = '22023';
  end if;
  if p_lang is not null then
    update nohut_private.app_users set app_language = p_lang where user_id = uid and app_language is distinct from p_lang;
  end if;
  select u.app_language into saved from nohut_private.app_users u where u.user_id = uid;
  return jsonb_build_object('status', 'ok', 'lang', saved);
end $$;
revoke all on function public.nohut_app_language(uuid, text, bigint, text) from public, anon, authenticated, service_role;
grant execute on function public.nohut_app_language(uuid, text, bigint, text) to authenticated;

do $do$
declare
  def text := pg_get_functiondef('nohut_private.app_push_claim(uuid)'::regprocedure);
  old constant text := $q$'endpoint', s.endpoint,$q$;
begin
  if (length(def) - length(replace(def, old, ''))) / length(old) <> 1 then
    raise exception 'app_push_claim changed; review this migration';
  end if;
  execute replace(def, old, $q$'lang', coalesce(u.app_language, 'tr'), 'endpoint', s.endpoint,$q$);
end $do$;
