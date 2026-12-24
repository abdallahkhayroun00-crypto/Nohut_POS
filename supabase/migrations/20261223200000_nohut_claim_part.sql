-- Owner 2026-12-23 ("reçu partiel"): a part of the money the restaurant owes a
-- person for a purchase. The part becomes its own paid row and the open row
-- keeps the rest, so every sum of open rows (phones, Nohut POS slip) stays right.
begin;
alter table nohut_private.staff_claims add column part_of uuid;

create or replace function nohut_private.claim_json(c nohut_private.staff_claims) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('id', c.claim_id, 'employeeId', c.employee_local_id, 'name', c.employee_name, 'kind', c.kind,
    'date', to_char(c.spent_on, 'YYYY-MM-DD'), 'amountCents', c.amount_kurus, 'what', c.what, 'place', c.place,
    'state', c.state, 'method', c.method, 'createdAt', c.created_at, 'decidedAt', c.decided_at,
    'byPerson', coalesce(c.decided_by = c.user_id, false), 'partOf', c.part_of)
$$;

create function public.nohut_staff_claim_part(p_device_id uuid, p_client text, p_permission_version bigint,
  p_id uuid, p_part_id uuid, p_method text, p_amount bigint, p_expected bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  c nohut_private.staff_claims;
  boss boolean;
  how text;
begin
  if p_id is null or p_part_id is null or p_id = p_part_id or p_method is null or p_method not in ('Nakit', 'Havale/EFT')
    or p_amount is null or p_amount < 1 then
    raise exception 'invalid part' using errcode = '22023';
  end if;
  boss := nohut_private.authorize(uid, sid, p_device_id, p_client, 'payroll.manage', p_permission_version) is not distinct from 'ok';
  if not boss and nohut_private.authorize(uid, sid, p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  select * into c from nohut_private.staff_claims x where x.claim_id = p_id and x.restaurant_id = u.restaurant_id
    and (boss or x.user_id = uid) for update;
  if not found then return jsonb_build_object('status', 'not_found'); end if;
  -- Sent twice: one part.
  if exists (select 1 from nohut_private.staff_claims x where x.claim_id = p_part_id and x.part_of = p_id) then
    return jsonb_build_object('status', 'ok'); end if;
  if c.state <> 'open' then return jsonb_build_object('status', 'already_decided'); end if;
  -- An advance is salary: it goes to Maaş whole.
  if c.kind <> 'masraf' then raise exception 'invalid part' using errcode = '22023'; end if;
  if c.amount_kurus is distinct from p_expected then return jsonb_build_object('status', 'changed'); end if;
  if p_amount >= c.amount_kurus then raise exception 'invalid part' using errcode = '22023'; end if;
  insert into nohut_private.staff_claims(claim_id, restaurant_id, user_id, employee_local_id, employee_name, kind, spent_on,
      amount_kurus, what, place, state, method, decided_at, decided_by, part_of)
    values (p_part_id, c.restaurant_id, c.user_id, c.employee_local_id, c.employee_name, c.kind, c.spent_on,
      p_amount, c.what, c.place, 'paid', p_method, now(), uid, p_id);
  update nohut_private.staff_claims set amount_kurus = amount_kurus - p_amount where claim_id = p_id;
  how := case p_method when 'Nakit' then 'Nakit' else 'IBAN havale' end || ' · ' || nohut_private.day_text(c.spent_on) || ' · ' || c.what
    || E'\nKalan ' || nohut_private.tl(c.amount_kurus - p_amount);
  if boss and c.user_id <> uid then
    perform nohut_private.notify_app(u.restaurant_id, 'claim:' || p_part_id || ':paid', 'personal', 'info', null,
      array['personel', 'yonetici'], c.employee_local_id, nohut_private.tl(p_amount) || ' ödendi · kısmi', how, now());
  elsif not boss then
    perform nohut_private.notify_app(u.restaurant_id, 'claim:' || p_part_id || ':received', 'payroll', 'info', 'payroll.manage',
      array['windows', 'yonetici'], null, c.employee_name || ' parasının bir kısmını aldı · ' || nohut_private.tl(p_amount), how, now());
  end if;
  return jsonb_build_object('status', 'ok');
end $$;
revoke all on function public.nohut_staff_claim_part(uuid, text, bigint, uuid, uuid, text, bigint, bigint) from public, anon, authenticated, service_role;
grant execute on function public.nohut_staff_claim_part(uuid, text, bigint, uuid, uuid, text, bigint, bigint) to authenticated;
commit;
