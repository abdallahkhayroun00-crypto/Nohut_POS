-- "Şimdi Onar" and the open purchases on the Mesai Fişi failed with HTTP 405
-- (23 Dec 2026): both functions were marked STABLE, so the API ran them
-- read-only, but checking the POS's token locks its row. No data changes.
alter function public.nohut_agent_recovery(text, bigint, bigint) volatile;
alter function public.nohut_agent_staff_claims(text) volatile;
-- The API keeps function properties in a cache.
notify pgrst, 'reload schema';
