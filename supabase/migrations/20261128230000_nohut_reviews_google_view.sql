-- Geri Bildirimler and Google İşletme Profili, read-only views for the
-- Personel app (owner request 2026-11-28). Mirrored from
-- docs/contracts/v1/permissions.json. Catalogue rows only: nobody receives a
-- grant here; Müdür/Yönetici templates carry the defaults for new accounts.
-- Replying stays with `reviews.reply` (Yönetici). Idempotent.
begin;

insert into nohut_private.operation_catalogue(operation_id, section, sensitivity, clients, default_roles) values
  ('reviews.view', 'integrations', 'normal', array['windows','personel','yonetici']::text[], array['Müdür','Yönetici']::text[]),
  ('google.view', 'integrations', 'normal', array['windows','personel','yonetici']::text[], array['Müdür','Yönetici']::text[])
on conflict (operation_id) do nothing;

commit;
