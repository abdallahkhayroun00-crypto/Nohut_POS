-- More guest notifications (owner 2026-12-18): a reminder before the visit,
-- "welcome" when staff mark the guest arrived in the POS, and "thank you"
-- after the bill is closed. Arrival and the bill exist only in the Windows
-- POS, so the agent reports them; the reminder is queued here when the POS
-- claims messages (every 45 s while it runs).
create function public.nohut_agent_reservation_guest_event(p_token text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare ag nohut_private.windows_agents; rid uuid; k text := p_payload->>'kind';
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  if k is null or k not in ('arrived', 'completed') or coalesce(p_payload->>'id', '') !~ '^[0-9a-f-]{36}$' then
    return jsonb_build_object('status', 'invalid');
  end if;
  select id into rid from nohut_private.reservation_inbox where id = (p_payload->>'id')::uuid;
  if rid is null then return jsonb_build_object('status', 'missing'); end if;
  insert into nohut_private.reservation_push_outbox(request_id, state, decision)
  select rid, k, k
   where exists (select from nohut_private.reservation_push_subs s where s.request_id = rid)
     and not exists (select from nohut_private.reservation_push_outbox o where o.request_id = rid and o.decision = k);
  return jsonb_build_object('status', 'ok');
end $$;

create or replace function public.nohut_agent_reservation_push_claim(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare ag nohut_private.windows_agents; out jsonb;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  -- Reminder: confirmed, starts within 2 hours, confirmed more than 30 minutes ago.
  insert into nohut_private.reservation_push_outbox(request_id, state, decision)
  select r.id, r.state, 'reminder' from nohut_private.reservation_inbox r
   where r.state = 'confirmed'
     and r.starts_at between now() + interval '5 minutes' and now() + interval '2 hours'
     and coalesce(r.reviewed_at, r.created_at) < now() - interval '30 minutes'
     and exists (select from nohut_private.reservation_push_subs s where s.request_id = r.id)
     and not exists (select from nohut_private.reservation_push_outbox o where o.request_id = r.id and o.decision = 'reminder');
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

revoke all on function public.nohut_agent_reservation_guest_event(text, jsonb) from public, anon, authenticated;
grant execute on function public.nohut_agent_reservation_guest_event(text, jsonb) to service_role;
