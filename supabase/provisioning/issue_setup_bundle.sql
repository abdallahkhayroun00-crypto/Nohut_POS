-- ONE-TIME SETUP BUNDLE for provisioning the Windows POS cloud agent.
--
-- Run this in the Supabase SQL editor (the trusted channel: it needs the
-- project's own database role; no key is copied anywhere). It issues a
-- single-use, restaurant-bound, 10-minute bootstrap ticket and prints the
-- bundle the owner pastes into the one-time Nohut setup on the cashier PC.
-- The PC then signs the owner in with password + MFA ONCE, registers itself
-- and stores a scoped, revocable agent token in Windows DPAPI. The POS itself
-- never logs in (it uses only its local 4-digit PIN).
--
-- Prerequisites (already part of the owner-provisioned control plane): one
-- restaurant, its active authority epoch, and the owner app user with a
-- verified TOTP factor. Refused when an approved Windows installation exists
-- (further PCs are approved from an existing one).
select jsonb_build_object(
         'v', 1,
         'restaurant', r.restaurant_id,
         'epoch', e.authority_epoch,
         'ticket', public.nohut_issue_windows_bootstrap(r.restaurant_id)
       )::text as setup_bundle
from nohut_private.restaurants r
join nohut_private.authority_epochs e on e.restaurant_id = r.restaurant_id and e.retired_at is null
order by r.created_at
limit 1;
