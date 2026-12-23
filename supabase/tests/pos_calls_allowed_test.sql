-- Every call of flutter_desktop/lib/supabase_agent_transport.dart uses the
-- public key plus the agent token: it must be open to anon, and must refuse a
-- token that is not a live agent.
begin;
do $$
declare
  fn text;
  p regprocedure;
  caught boolean := false;
begin
  foreach fn in array array['checkpoint', 'claim', 'complete', 'decide_link', 'ingest', 'link_requests', 'recovery', 'staff_claims',
    'report_notifications', 'report_owner_projection', 'report_platform_state', 'report_receipt', 'reservation_guest_event',
    'reservation_inbox', 'staff_profile_save', 'staff_profiles', 'staff_reservations', 'validate_claim'] loop
    select x.oid::regprocedure into strict p from pg_proc x
      where x.pronamespace = 'public'::regnamespace and x.proname = 'nohut_agent_' || fn;
    assert has_function_privilege('anon', p, 'execute'), fn || ' is closed to the POS';
  end loop;
  set local role anon;
  begin
    perform public.nohut_agent_reservation_guest_event(repeat('0', 64),
      '{"kind": "arrived", "id": "f5000000-0000-4000-8000-000000000001"}');
  exception when insufficient_privilege or invalid_authorization_specification then
    caught := true;
  end;
  reset role;
  assert caught, 'a wrong token was accepted';
end $$;
rollback;
