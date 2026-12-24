-- Personel changes the amount of a product on an open bill from the phone
-- (owner 2026-12-23). Nothing else is given with it.
begin;
do $$
begin
  assert (select default_roles from nohut_private.operation_catalogue where operation_id = 'orders.edit')
    = array['Personel', 'Müdür', 'Yönetici'], 'new Personel accounts get it too';
  assert not exists (select 1 from nohut_private.operation_catalogue
    where operation_id in ('payments.refund', 'payments.correct') and 'Personel' = any(default_roles)), 'refunds stay with the manager';
end $$;
rollback;
