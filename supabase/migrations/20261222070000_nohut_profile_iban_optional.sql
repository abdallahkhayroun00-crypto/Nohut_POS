-- Owner 2026-12-22 ("iban is facultative"): "Bilgilerim" could not be saved
-- without an IBAN, because the check treated an empty IBAN as a wrong one.
-- Only this check changes; no row is read, changed or deleted.
alter table nohut_private.staff_profiles drop constraint staff_profiles_iban_check;
alter table nohut_private.staff_profiles add constraint staff_profiles_iban_check
  check (iban is null or nohut_private.iban_ok(iban));
