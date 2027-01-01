-- Review candidate only. Generate a migration with the Supabase CLI after review.
-- No employer identifiers, tenant IDs, employee data or test secrets in source.
create or replace function nohut_private.personel_employer_pdf_header(
  p_device_id uuid, p_client text, p_permission_version bigint
) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  header jsonb;
begin
  if uid is null or sid is null or p_client is distinct from 'personel'
     or nohut_private.authorize(uid, sid, p_device_id, p_client,
       'payroll.self.view', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  if not found or u.active is distinct from true
     or u.role_template is distinct from 'Personel'
     or u.pos_employee_id is null or u.restaurant_id is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select s.decrypted_secret::jsonb into strict header
    from vault.decrypted_secrets s
    where s.name = 'nohut_personel_employer_pdf_header_v1'
      and s.decrypted_secret::jsonb->>'restaurant_id' = u.restaurant_id::text;
  if exists (
    select 1 from unnest(array['business','employer','address','tax_office']) as k(key)
    where jsonb_typeof(header->k.key) is distinct from 'string'
      or length(btrim(header->>k.key)) not between 1 and 160
  ) or jsonb_typeof(header->'tax_number') is distinct from 'string'
    or (header->>'tax_number') !~ '^[0-9]{10,11}$' then
    return jsonb_build_object('status', 'unavailable');
  end if;
  return jsonb_build_object('status','ok',
    'business',header->>'business','employer',header->>'employer',
    'address',header->>'address','tax_office',header->>'tax_office',
    'tax_number',header->>'tax_number');
exception
  when no_data_found or too_many_rows or invalid_text_representation then
    return jsonb_build_object('status', 'unavailable');
end;
$$;
revoke all on function nohut_private.personel_employer_pdf_header(uuid,text,bigint)
  from public, anon, authenticated, service_role;

-- Same authenticated RPC bridge pattern as nohut_staff_money_view.
-- No broad grant to private schema or Vault.
create or replace function public.nohut_personel_employer_pdf_header(
  p_device_id uuid, p_client text, p_permission_version bigint
) returns jsonb
language sql stable security definer set search_path = ''
as $$
  select nohut_private.personel_employer_pdf_header(p_device_id,p_client,p_permission_version);
$$;
revoke all on function public.nohut_personel_employer_pdf_header(uuid,text,bigint)
  from public, anon, authenticated, service_role;
grant execute on function public.nohut_personel_employer_pdf_header(uuid,text,bigint)
  to authenticated;
