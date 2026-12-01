-- TRUSTED SQL EDITOR ONLY. Not a migration; never run unattended.
-- Replace the three placeholders only after independently verifying the existing
-- owner Auth UUID and local POS employee ID, and completing provider TOTP.
-- This script refuses a nonempty control plane and never updates existing rows.
begin;
do $bootstrap$
declare
  owner_id uuid := null; -- verified existing Auth UUID, not the local account UUID
  employee_id integer := null; -- verified existing local employee ID
  cloud_alias text := null; -- explicitly approved ASCII alias, e.g. owner1
  rid uuid;
  ep uuid;
begin
  if owner_id is null or employee_id is null or employee_id <= 0 or
     cloud_alias is null or cloud_alias !~ '^[a-z0-9][a-z0-9._-]{2,31}$' then
    raise exception 'verified_owner_identity_and_employee_id_required';
  end if;
  lock table nohut_private.restaurants, nohut_private.authority_epochs,
    nohut_private.app_users in share row exclusive mode;
  if exists (select 1 from nohut_private.restaurants) or
     exists (select 1 from nohut_private.authority_epochs) or
     exists (select 1 from nohut_private.app_users) then
    raise exception 'control_plane_already_initialized';
  end if;
  if not exists (select 1 from auth.users u where u.id = owner_id and
     u.email is not null and u.email_confirmed_at is not null) or
     not exists (select 1 from auth.mfa_factors f where f.user_id=owner_id
       and f.factor_type='totp' and f.status='verified') then
    raise exception 'confirmed_existing_owner_with_verified_totp_required';
  end if;
  rid := gen_random_uuid();
  ep := gen_random_uuid();
  insert into nohut_private.restaurants(restaurant_id) values(rid);
  insert into nohut_private.authority_epochs(restaurant_id,authority_epoch) values(rid,ep);
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template,is_owner)
    values(owner_id,rid,cloud_alias,employee_id,'Yönetici',true);
end;
$bootstrap$;
commit;
-- Inspect counts and bindings through the trusted dashboard. Separately issue
-- the 10-minute setup ticket only when the owner is physically ready.
