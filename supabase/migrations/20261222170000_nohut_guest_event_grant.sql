-- The POS reports "guest arrived" and "bill closed" with its own token and the
-- public key, like every other nohut_agent_* call. This one was open only to
-- service_role, so the POS was refused and the guest got no welcome or thank
-- you message. The function still refuses anyone without a live agent token.
grant execute on function public.nohut_agent_reservation_guest_event(text, jsonb) to anon, authenticated;
