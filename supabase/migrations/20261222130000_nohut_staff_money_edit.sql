-- Owner 2026-12-22: "Avans ve alacak" can be corrected in full, also after
-- "Geri Al" by mistake; Yönetici sees every detail; dates decide the order.
-- Also for the phones: campaigns while Nohut POS has not reported its menu
-- yet, and which open Gel-Al orders belong to the same customer (number only,
-- never a name or phone).
--
-- Functions only: no table, order, payment, claim or account row changes.

create or replace function nohut_private.claim_json(c nohut_private.staff_claims) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('id', c.claim_id, 'employeeId', c.employee_local_id, 'name', c.employee_name, 'kind', c.kind,
    'date', to_char(c.spent_on, 'YYYY-MM-DD'), 'amountCents', c.amount_kurus, 'what', c.what, 'place', c.place,
    'state', c.state, 'method', c.method, 'createdAt', c.created_at, 'decidedAt', c.decided_at,
    'byPerson', coalesce(c.decided_by = c.user_id, false))
$$;

-- An older Nohut POS ignores `replaces` and would write the correction as a
-- second payment. So recorded payments are only corrected from the phone after
-- a POS that understands it has reported `payEdit`.
create function nohut_private.pos_edits_payments(p_restaurant uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from nohut_private.owner_projections o where o.restaurant_id = p_restaurant
    and o.kind = 'ordering_menu' and o.payload->'payEdit' = 'true'::jsonb)
$$;

-- A payment counts once: a corrected one and its correction are both left out.
create function nohut_private.staff_payments(p_restaurant uuid, p_employee bigint, p_since date) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('kind', p.kind, 'method', p.method, 'amountCents', p.amount_kurus,
      'paidOn', to_char(p.paid_on, 'YYYY-MM-DD'), 'weekStart', to_char(p.week_start, 'YYYY-MM-DD'), 'note', p.note,
      'employeeId', i.local_id, 'name', e.display_name,
      -- Written by the person on the phone: that person may correct it.
      'requestId', case when nohut_private.pos_edits_payments(p_restaurant) and p.actor_label like '%(kendi bildirimi)' and p.source_reference ~ '^pp_[0-9a-f-]{36}$'
        then substr(p.source_reference, 4) end)
      order by p.paid_on desc, p.recorded_at desc), '[]'::jsonb)
    from nohut_private.payroll_payments p
    join nohut_private.employee_source_ids i on i.restaurant_id = p.restaurant_id and i.employee_id = p.employee_id
    join nohut_private.employees e on e.restaurant_id = p.restaurant_id and e.employee_id = p.employee_id
   where p.restaurant_id = p_restaurant and (p_employee is null or i.local_id = p_employee) and p.deleted_at is null
     and p.paid_on > p_since and p.reverses_id is null
     and not exists (select 1 from nohut_private.payroll_payments x
       where x.restaurant_id = p.restaurant_id and x.reverses_id = p.payment_id and x.deleted_at is null)
$$;

-- "Aldım" rows not in the POS copy yet (or refused by it). p_user null: everyone.
create function nohut_private.staff_received(p_restaurant uuid, p_user uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('requestId', c.request_id, 'kind', c.envelope->'payload'->>'kind',
      'method', c.envelope->'payload'->>'method', 'amountCents', (c.envelope->'payload'->>'amountCents')::bigint,
      'paidOn', c.envelope->'payload'->>'paidOn', 'weekStart', c.envelope->'payload'->>'weekStart',
      'note', c.envelope->'payload'->>'note', 'replaces', c.envelope->'payload'->>'replaces',
      'void', coalesce(c.envelope->'payload'->'void' = 'true'::jsonb, false),
      'employeeId', a.pos_employee_id, 'name', coalesce(e.display_name, a.username),
      'state', case when c.state = 'pending' and c.expires_at <= now() then 'expired' else c.state end,
      'message', c.result->>'message') order by c.envelope->'payload'->>'paidOn' desc, c.issued_at desc), '[]'::jsonb)
    from nohut_private.commands c
    join nohut_private.app_users a on a.user_id::text = c.envelope->>'actor_user_id' and a.restaurant_id = c.restaurant_id
    left join nohut_private.employee_source_ids i on i.restaurant_id = a.restaurant_id and i.local_id = a.pos_employee_id
    left join nohut_private.employees e on e.restaurant_id = i.restaurant_id and e.employee_id = i.employee_id
   where c.restaurant_id = p_restaurant and (p_user is null or a.user_id = p_user)
     and c.envelope->>'action_type' = 'pay_received' and c.issued_at > now() - interval '8 days'
     and c.result->>'code' is distinct from 'taken_back'
     and (c.state <> 'confirmed' or c.issued_at > now() - interval '10 minutes')
     and not exists (select 1 from nohut_private.payroll_payments x
       where x.restaurant_id = p_restaurant and x.source_reference = 'pp_' || c.request_id)
$$;

create or replace function public.nohut_staff_money_view(p_device_id uuid, p_client text, p_permission_version bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  can_pay boolean;
  boss boolean;
begin
  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  can_pay := nohut_private.authorize(uid, sid, p_device_id, p_client, 'payroll.self.view', p_permission_version) = 'ok';
  boss := nohut_private.authorize(uid, sid, p_device_id, p_client, 'payroll.manage', p_permission_version) = 'ok';
  return jsonb_build_object('status', 'ok', 'linked', u.pos_employee_id is not null, 'manage', boss, 'canEdit', true,
    'canReplace', nohut_private.pos_edits_payments(u.restaurant_id),
    'today', to_char((now() at time zone 'Europe/Istanbul')::date, 'YYYY-MM-DD'),
    'claims', (select coalesce(jsonb_agg(nohut_private.claim_json(c) order by c.spent_on desc, c.created_at desc), '[]'::jsonb)
       from nohut_private.staff_claims c where c.user_id = uid and (c.state = 'open' or c.created_at > now() - interval '120 days')),
    'payments', case when can_pay and u.pos_employee_id is not null
      then nohut_private.staff_payments(u.restaurant_id, u.pos_employee_id, current_date - 120) else '[]'::jsonb end,
    'received', nohut_private.staff_received(u.restaurant_id, uid),
    'team', case when boss then (
       select coalesce(jsonb_agg(nohut_private.claim_json(c) order by (c.state = 'open') desc, c.spent_on desc, c.created_at desc), '[]'::jsonb)
         from nohut_private.staff_claims c where c.restaurant_id = u.restaurant_id and c.state <> 'cancelled'
          and (c.state = 'open' or c.decided_at > now() - interval '45 days')) end,
    'teamPayments', case when boss then nohut_private.staff_payments(u.restaurant_id, null, current_date - 45) end,
    'teamReceived', case when boss then nohut_private.staff_received(u.restaurant_id, null) end);
end $$;

-- Corrects a row: date, amount, what, where. p_state 'open' also brings back a
-- row that was taken back, refused or marked paid by mistake.
--   the person: own rows, except one the Yönetici marked paid;
--   payroll.manage: every row. A paid advance is in Maaş and is corrected there.
create function public.nohut_staff_claim_edit(p_device_id uuid, p_client text, p_permission_version bigint,
  p_id uuid, p_day date, p_amount bigint, p_what text, p_place text default null, p_state text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  c nohut_private.staff_claims;
  boss boolean;
  spot text := nullif(btrim(coalesce(p_place, '')), '');
  today date := (now() at time zone 'Europe/Istanbul')::date;
  details text;
begin
  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  boss := nohut_private.authorize(uid, sid, p_device_id, p_client, 'payroll.manage', p_permission_version) is not distinct from 'ok';
  if p_id is null or p_day is null or p_day > today or p_amount is null or p_amount not between 1 and 10000000
    or length(btrim(coalesce(p_what, ''))) not between 1 and 200 or length(coalesce(spot, '')) > 120
    or p_state <> 'open' then
    raise exception 'invalid claim' using errcode = '22023';
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  select * into c from nohut_private.staff_claims x where x.claim_id = p_id and x.restaurant_id = u.restaurant_id
    and (boss or x.user_id = uid) for update;
  if not found then return jsonb_build_object('status', 'not_found'); end if;
  if c.state = 'paid' and (c.kind = 'avans' or not boss and c.decided_by is distinct from uid) then
    return jsonb_build_object('status', 'already_decided'); end if;
  if p_day < today - 120 and p_day <> c.spent_on then raise exception 'invalid claim' using errcode = '22023'; end if;
  if p_state = 'open' and c.state <> 'open' and (select count(*) from nohut_private.staff_claims x
      where x.user_id = c.user_id and x.state = 'open') >= 50 then return jsonb_build_object('status', 'too_many'); end if;
  if (c.spent_on, c.amount_kurus, c.what, c.place, c.state) is not distinct from
     (p_day, p_amount, btrim(p_what), spot, coalesce(p_state, c.state)) then return jsonb_build_object('status', 'ok'); end if;
  update nohut_private.staff_claims x set spent_on = p_day, amount_kurus = p_amount, what = btrim(p_what), place = spot,
      state = coalesce(p_state, x.state), method = case when p_state = 'open' then null else x.method end,
      decided_at = case when p_state = 'open' then null else x.decided_at end,
      decided_by = case when p_state = 'open' then null else x.decided_by end
   where x.claim_id = p_id;
  details := nohut_private.day_text(p_day) || ' · ' || btrim(p_what) || coalesce(' · ' || spot, '');
  if c.amount_kurus <> p_amount then details := 'Eski tutar ' || nohut_private.tl(c.amount_kurus) || ' · ' || details; end if;
  if c.user_id = uid then
    if coalesce(p_state, c.state) <> 'cancelled' then
      perform nohut_private.notify_app(u.restaurant_id, 'claim:' || p_id || ':edit:' || gen_random_uuid(), 'payroll', 'info', 'payroll.manage',
        array['windows', 'yonetici'], null, c.employee_name || case when p_state = 'open' and c.state <> 'open' then ' kaydı tekrar açtı · '
          else ' kaydını düzeltti · ' end || nohut_private.tl(p_amount), details, now());
    end if;
  else
    perform nohut_private.notify_app(u.restaurant_id, 'claim:' || p_id || ':edit:' || gen_random_uuid(), 'personal', 'info', null,
      array['personel', 'yonetici'], c.employee_local_id, 'Kaydınız düzeltildi · ' || nohut_private.tl(p_amount), details, now());
  end if;
  return jsonb_build_object('status', 'ok');
end $$;

-- "Aldım" that Nohut POS has not read yet: taken back, never executed.
create function public.nohut_staff_received_cancel(p_device_id uuid, p_client text, p_permission_version bigint, p_request_id text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  rid uuid;
  p jsonb;
begin
  if nohut_private.authorize(uid, nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
      p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select restaurant_id into rid from nohut_private.app_users where user_id = uid;
  update nohut_private.commands c set state = 'expired',
      result = jsonb_build_object('state', 'expired', 'code', 'taken_back', 'message', 'Personel geri aldı')
   where c.restaurant_id = rid and c.request_id = p_request_id and c.state = 'pending'
     and c.envelope->>'actor_user_id' = uid::text and c.envelope->>'action_type' = 'pay_received'
  returning c.envelope->'payload' into p;
  if not found then return jsonb_build_object('status', 'not_waiting'); end if;
  if exists (select 1 from nohut_private.cloud_notifications n where n.restaurant_id = rid and n.notification_id = 'received:' || p_request_id) then
    perform nohut_private.notify_app(rid, 'received:' || p_request_id || ':back', 'payroll', 'info', 'payroll.manage', array['windows', 'yonetici'], null,
      coalesce((select e.display_name from nohut_private.app_users a
        join nohut_private.employee_source_ids i on i.restaurant_id = a.restaurant_id and i.local_id = a.pos_employee_id
        join nohut_private.employees e on e.restaurant_id = i.restaurant_id and e.employee_id = i.employee_id where a.user_id = uid), 'Personel')
        || ' “aldım” kaydını geri aldı · ' || nohut_private.tl((p->>'amountCents')::bigint),
      nohut_private.day_text((p->>'paidOn')::date) || ' · henüz maaşa işlenmemişti.', now());
  end if;
  return jsonb_build_object('status', 'ok');
end $$;

-- "Ödendi" / "Aldım" carries the amount on the screen: a row corrected in
-- between is not marked with another amount. Without it: as before.
do $mig$
declare
  def text := pg_get_functiondef('public.nohut_staff_claim_decide(uuid,text,bigint,uuid,text,text)'::regprocedure);
  a constant text := 'p_method text DEFAULT NULL::text)';
  b constant text := '  if c.state <> ''open'' then return';
begin
  if (length(def) - length(replace(def, a, ''))) <> length(a) or (length(def) - length(replace(def, b, ''))) <> length(b) then
    raise exception 'claim_decide: anchor not found'; end if;
  drop function public.nohut_staff_claim_decide(uuid, text, bigint, uuid, text, text);
  execute replace(replace(def, a, 'p_method text DEFAULT NULL::text, p_amount bigint DEFAULT NULL::bigint)'), b,
    '  if c.state = ''open'' and p_state = ''paid'' and p_amount is not null and p_amount <> c.amount_kurus then
    return jsonb_build_object(''status'', ''changed''); end if;' || E'\n' || b);
end $mig$;

-- pay_received may replace ("replaces") or delete ("void") the person's own
-- earlier "aldım"; Nohut POS checks whose it is and writes the correction.
do $mig$
declare def text; n int; patch record;
begin
  for patch in select * from (values
    ('nohut_private.validate_command_payload(text,jsonb)',
     '{"note":"string","expectedPaidCents":"nullable_integer"}',
     '{"note":"string","expectedPaidCents":"nullable_integer","replaces":"string","void":"boolean"}'),
    ('nohut_private.validate_command_payload(text,jsonb)',
     '    perform (p->>''weekStart'')::date, (p->>''paidOn'')::date;',
     E'    if p ? ''replaces'' and p->>''replaces'' !~ ''^[0-9a-f-]{36}$'' or p ? ''void'' and not (p ? ''replaces'') then\n      raise exception ''invalid correction'' using errcode = ''22023'';\n    end if;\n    perform (p->>''weekStart'')::date, (p->>''paidOn'')::date;'),
    ('nohut_private.staff_reminders(timestamptz)',
     'case r.p->>''kind'' when ''Avans'' then ',
     'case when r.p->''void'' = ''true''::jsonb then '' “aldım” kaydını sildi · '' when r.p ? ''replaces'' then '' “aldım” kaydını düzeltti · '' when r.p->>''kind'' = ''Avans'' then ')
  ) v(fn, anchor, replacement)
  loop
    def := pg_get_functiondef(patch.fn::regprocedure);
    n := (length(def) - length(replace(def, patch.anchor, ''))) / length(patch.anchor);
    if n <> 1 then raise exception 'anchor for % found % times', patch.fn, n; end if;
    execute replace(def, patch.anchor, patch.replacement);
  end loop;
end $mig$;

-- ------------------------------------------------------------- order screen
-- Same number as campaignProductId() in Nohut POS, so the order is accepted.
create function nohut_private.campaign_product_id(p_key text) returns bigint
language plpgsql immutable strict set search_path = '' as $$
declare h bigint := 2166136261; i int;
begin
  for i in 1..length(p_key) loop
    h := ((h # ascii(substr(p_key, i, 1))) * 16777619) & 2147483647;
  end loop;
  return -100000 - h;
end $$;

-- Campaigns that can be sold now. Used only until Nohut POS reports its own
-- menu, which also has the products to change one by one.
create function nohut_private.campaign_menu(p_restaurant uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', nohut_private.campaign_product_id(c.local_key), 'name', v.label_tr,
      'category', 'campaign', 'price', v.price_kurus / 100.0, 'active', true, 'soldOut', false,
      'components', (select coalesce(jsonb_agg(jsonb_build_object('name',
          case jsonb_typeof(x.value) when 'object' then x.value->>'tr' else x.value#>>'{}' end) order by x.ordinality), '[]'::jsonb)
        from jsonb_array_elements(case when jsonb_typeof(v.items) = 'array' then v.items else '[]'::jsonb end) with ordinality x))
      order by v.label_tr), '[]'::jsonb)
    from nohut_private.campaigns c
    join nohut_private.campaign_versions v on v.restaurant_id = c.restaurant_id and v.campaign_id = c.campaign_id
      and v.campaign_version_id = c.current_version_id
   where c.restaurant_id = p_restaurant and c.deleted_at is null and v.deleted_at is null and v.active and c.local_key ~ '^[ -~]+$'
     and btrim(coalesce(v.label_tr, '')) <> '' and v.price_kurus > 0
     and (v.starts_at is null or v.starts_at <= now()) and (v.ends_at is null or v.ends_at > now())
     and not exists (select 1 from nohut_private.owner_projections o where o.restaurant_id = p_restaurant and o.kind = 'ordering_menu')
$$;

do $mig$
declare
  def text := pg_get_functiondef('public.nohut_staff_state(uuid,text)'::regprocedure);
  patch record; n int;
begin
  for patch in select * from (values
    ('p.deleted_at is null and v.deleted_at is null and p.local_id is not null;',
     E'p.deleted_at is null and v.deleted_at is null and p.local_id is not null;\n    menu := menu || nohut_private.campaign_menu(rid);'),
    ('''active'', e.active)',
     '''active'', e.active, ''localId'', (select min(i.local_id) from nohut_private.employee_source_ids i where i.restaurant_id = e.restaurant_id and i.employee_id = e.employee_id))'),
    ('''serviceStatus'', o.service_status,',
     '''serviceStatus'', o.service_status, ''customerLocalId'', case when o.channel = ''gel_al'' then o.customer_local_id end,')
  ) v(anchor, replacement)
  loop
    n := (length(def) - length(replace(def, patch.anchor, ''))) / length(patch.anchor);
    if n <> 1 then raise exception 'staff_state: % found % times', patch.anchor, n; end if;
    def := replace(def, patch.anchor, patch.replacement);
  end loop;
  execute def;
end $mig$;

-- ------------------------------------------------------------------- grants
revoke all on function nohut_private.claim_json(nohut_private.staff_claims), nohut_private.pos_edits_payments(uuid), nohut_private.staff_payments(uuid, bigint, date),
  nohut_private.staff_received(uuid, uuid), nohut_private.campaign_product_id(text), nohut_private.campaign_menu(uuid)
  from public, anon, authenticated;
revoke all on function public.nohut_staff_money_view(uuid, text, bigint),
  public.nohut_staff_claim_edit(uuid, text, bigint, uuid, date, bigint, text, text, text),
  public.nohut_staff_received_cancel(uuid, text, bigint, text),
  public.nohut_staff_claim_decide(uuid, text, bigint, uuid, text, text, bigint),
  public.nohut_staff_state(uuid, text) from public, anon;
grant execute on function public.nohut_staff_money_view(uuid, text, bigint),
  public.nohut_staff_claim_edit(uuid, text, bigint, uuid, date, bigint, text, text, text),
  public.nohut_staff_received_cancel(uuid, text, bigint, text),
  public.nohut_staff_claim_decide(uuid, text, bigint, uuid, text, text, bigint),
  public.nohut_staff_state(uuid, text) to authenticated;
