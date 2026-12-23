-- Owner 2026-12-23 (decision card "yes, staff and manager"): Personel may change
-- the amount of a product on an open bill from the phone, like on Nohut POS.
-- Nohut POS still checks the bill and keeps who changed what (lineEdits).
-- Additive: no order, payment, account or other permission is changed.
update nohut_private.operation_catalogue
   set default_roles = array['Personel', 'Müdür', 'Yönetici']::text[]
 where operation_id = 'orders.edit';
insert into nohut_private.user_grants(user_id, operation_id, granted_by)
select u.user_id, 'orders.edit', coalesce((select o.user_id from nohut_private.app_users o
         where o.restaurant_id = u.restaurant_id and o.is_owner limit 1), u.user_id)
  from nohut_private.app_users u
 where u.role_template = 'Personel' and u.active
on conflict do nothing;
