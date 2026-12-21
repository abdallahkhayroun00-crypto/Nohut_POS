-- Mesai and Vardiya are written from the phone while Nohut POS is off (owner
-- 2026-12-21/22). The computer was switched off at 22:32, "Çıkış 22:35" was
-- sent at 22:34 and expired 15 minutes later. These actions carry their own
-- dates and times, so they wait up to 7 days for the POS, and the phone shows
-- them meanwhile. Orders, payments and everything else keep their short life.
begin;
create function nohut_private.waits_for_pos(p_action text) returns boolean
language sql immutable parallel safe set search_path = '' as $$
  select coalesce(p_action in ('work_save', 'work_void', 'plan_save', 'plan_cancel', 'plan_copy_week', 'week_submit'), false)
$$;
revoke all on function nohut_private.waits_for_pos(text) from public, anon, authenticated, service_role;

alter table nohut_private.commands drop constraint commands_check;
alter table nohut_private.commands add constraint commands_check check (
  expires_at > issued_at and expires_at <= issued_at +
    case when envelope->>'action_type' in ('work_save', 'work_void', 'plan_save', 'plan_cancel', 'plan_copy_week', 'week_submit')
      then interval '7 days' else interval '15 minutes' end);
create index commands_work_actor_idx on nohut_private.commands ((envelope->>'actor_user_id'), issued_at)
  where envelope->>'action_type' in ('work_save', 'work_void', 'plan_save', 'plan_cancel', 'plan_copy_week', 'week_submit');

do $$
declare f text; g text;
begin
  f := pg_get_functiondef('nohut_private.enqueue_command(uuid, uuid, uuid, text, bigint, uuid, text, text)'::regprocedure);
  g := replace(f, $a$    ttl := interval '10 minutes';
$a$, $a$    ttl := interval '10 minutes';
  elsif nohut_private.waits_for_pos(p_action) then
    ttl := interval '7 days';
$a$);
  if g = f then raise exception 'enqueue_command: ttl not found'; end if;
  execute g;

  -- Going home and signing out must not cancel one's own waiting Mesai. The
  -- device, account, permission version and grant still have to be valid.
  f := pg_get_functiondef('nohut_private.command_still_authorized(uuid, jsonb)'::regprocedure);
  g := replace(f, $a$p_env->>'operation',v) is distinct from 'ok' then$a$,
    $a$p_env->>'operation',v) is distinct from 'ok'
    and not (nohut_private.waits_for_pos(p_env->>'action_type') and p_env->>'operation' = 'shifts.self'
      and nohut_private.authorize(u,s,d,p_env->>'client',p_env->>'operation',v) = 'session_revoked'
      and exists(select 1 from nohut_private.sessions x where x.session_id=s and x.user_id=u and x.device_id=d)
      and exists(select 1 from nohut_private.app_users x where x.user_id=u and x.permission_version=v
        and (x.is_owner or exists(select 1 from nohut_private.user_grants k
          where k.user_id=u and k.operation_id='shifts.self')))) then$a$);
  if g = f then raise exception 'command_still_authorized: check not found'; end if;
  execute g;
end $$;

-- The person's own Mesai/Vardiya writes the POS copy may not show yet:
-- waiting, just saved, or refused (until written again).
create function public.nohut_work_writes(p_device_id uuid, p_client text, p_permission_version bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  items jsonb;
begin
  if nohut_private.authorize(uid, nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
      p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  with mine as (
    select c.request_id, c.issued_at, c.envelope->'payload' as p, c.result->>'message' as message,
           case when c.state = 'pending' and c.expires_at <= now() then 'expired' else c.state end as state
      from nohut_private.commands c
     where c.envelope->>'actor_user_id' = uid::text and c.issued_at > now() - interval '7 days'
       and c.envelope->>'action_type' in ('work_save', 'work_void', 'plan_save', 'plan_cancel', 'plan_copy_week', 'week_submit'))
  select coalesce(jsonb_agg(jsonb_build_object('requestId', m.request_id, 'issuedAt', m.issued_at,
      'state', m.state, 'payload', m.p, 'message', m.message) order by m.issued_at), '[]'::jsonb)
    into items
    from (select * from mine order by issued_at desc limit 100) m
   where m.state in ('pending', 'processing')
      or (m.state = 'confirmed' and m.issued_at > now() - interval '10 minutes')
      or (m.state in ('rejected', 'conflict', 'expired', 'reconciliation_required')
          and m.issued_at > now() - interval '3 days'
          and not exists (select 1 from mine l where l.issued_at > m.issued_at
            and l.state in ('pending', 'processing', 'confirmed')
            and (l.p->>'id' = m.p->>'id' or l.p->>'date' = m.p->>'date' or l.p->>'action' = m.p->>'action' and l.p->>'date' is null)));
  return jsonb_build_object('status', 'ok', 'items', items);
end $$;
revoke all on function public.nohut_work_writes(uuid, text, bigint) from public, anon, authenticated, service_role;
grant execute on function public.nohut_work_writes(uuid, text, bigint) to authenticated;
commit;
