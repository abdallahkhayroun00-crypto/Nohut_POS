-- Website reservations reach the Windows POS (owner 2026-12-18): the
-- enrolled Windows agent pulls the cloud inbox and records its decisions.
-- Windows runs the owner session (no login on Windows), so decisions are
-- recorded as the restaurant owner, exactly like the /yonetim page does.
create or replace function public.nohut_agent_reservation_inbox(p_token text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ag nohut_private.windows_agents;
  a text := p_payload->>'action';
  owner uuid;
  x jsonb;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  if a = 'pull' then
    return jsonb_build_object('status', 'ok', 'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', b.id, 'reference', upper(left(b.id::text, 8)), 'slot', b.starts_at, 'party', b.party,
        'tables', b.seats, 'join', b.together, 'name', b.full_name, 'phone', b.phone, 'food', b.food,
        'state', b.state, 'revision', b.revision, 'proposal', b.proposal, 'decision', b.decision,
        'createdAt', b.created_at) order by b.starts_at)
      from (select * from nohut_private.reservation_inbox
             where starts_at > now() - interval '1 day' order by starts_at limit 250) b), '[]'::jsonb));
  end if;
  if a not in ('confirmed', 'declined', 'cancelled', 'accept', 'reject') then
    raise exception 'invalid_reservation_action' using errcode = '22023';
  end if;
  select u.user_id into owner from nohut_private.app_users u
   where u.restaurant_id = ag.restaurant_id and u.is_owner and u.active and u.deactivated_at is null
   order by u.created_at limit 1;
  if owner is null then raise exception 'denied' using errcode = '42501'; end if;
  begin
    x := public.nohut_reservation_v2(jsonb_build_object('action', a, 'actor', owner,
      'id', p_payload->>'id', 'revision', coalesce((p_payload->>'revision')::int, 0),
      'reference', coalesce(nullif(trim(p_payload->>'reference'), ''), 'POS')));
  exception when others then
    if sqlerrm in ('conflict', 'stale', 'reference', 'denied') then
      return jsonb_build_object('status', sqlerrm);
    end if;
    raise;
  end;
  return jsonb_build_object('status', 'ok', 'result', x);
end $$;
revoke all on function public.nohut_agent_reservation_inbox(text, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.nohut_agent_reservation_inbox(text, jsonb) to anon, authenticated;
