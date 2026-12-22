-- Owner 2026-12-22:
--  1. "Kampanyalar not shown when taking an order in the PWA/APK": the cloud
--     menu is built from products only, and command_line refused the negative
--     product id a campaign has on the POS. Nohut POS now reports the extra
--     ordering rows (campaigns valid now, internal products, Ek Lavaş) as
--     projection 'ordering_menu'.
--  2. Açık Hesaplar on the phones: projection 'open_accounts' (name, amounts,
--     order ids; never a phone number), command print_account ("Tümünün
--     Fişini Yazdır"), and a customer name or an existing account on a Gel-Al
--     order sent from a phone. Phone numbers stay refused.
--
-- No order, payment, shift or employee row is read, changed or deleted.

alter table nohut_private.owner_projections drop constraint if exists owner_projections_kind_check;
alter table nohut_private.owner_projections add constraint owner_projections_kind_check
  check (kind in ('market_prices', 'google_profile', 'platform_reviews', 'ordering_menu', 'open_accounts'));

create or replace function public.nohut_agent_report_owner_projection(p_token text, p_kind text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ag nohut_private.windows_agents;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  if p_kind not in ('market_prices', 'google_profile', 'platform_reviews', 'ordering_menu', 'open_accounts') or p_payload is null
    or jsonb_typeof(p_payload) <> 'object' or octet_length(p_payload::text) > 1048576 then
    raise exception 'invalid_projection' using errcode = '22023';
  end if;
  if nohut_private.contains_forbidden_secret_key(p_payload) then
    raise exception 'credentials forbidden in projection' using errcode = '42501';
  end if;
  insert into nohut_private.owner_projections(restaurant_id, kind, payload, source_revision, updated_at)
  values (ag.restaurant_id, p_kind, p_payload,
          case when jsonb_typeof(p_payload->'sourceRevision') = 'number' then (p_payload->>'sourceRevision')::bigint end,
          clock_timestamp())
  on conflict (restaurant_id, kind) do update set
    payload = excluded.payload, source_revision = excluded.source_revision, updated_at = excluded.updated_at;
  return jsonb_build_object('status', 'ok');
end $$;
revoke all on function public.nohut_agent_report_owner_projection(text, text, jsonb) from public, authenticated, service_role;
grant execute on function public.nohut_agent_report_owner_projection(text, text, jsonb) to anon;

create or replace function public.nohut_owner_projection_view(
  p_device_id uuid, p_client text, p_permission_version bigint, p_kind text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
  u nohut_private.app_users;
  op text := case p_kind when 'market_prices' then 'dashboard.view' when 'google_profile' then 'google.view'
    when 'platform_reviews' then 'reviews.view'
    when 'ordering_menu' then 'menu.view' when 'open_accounts' then 'payments.take' end;
  row nohut_private.owner_projections;
begin
  if uid is null or sid is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if op is null then return jsonb_build_object('status', 'invalid_kind'); end if;
  if nohut_private.authorize(uid, sid, p_device_id, p_client, op, p_permission_version) is distinct from 'ok' then
    return jsonb_build_object('status', 'forbidden');
  end if;
  select * into u from nohut_private.app_users where user_id = uid;
  select * into row from nohut_private.owner_projections p
   where p.restaurant_id = u.restaurant_id and p.kind = p_kind;
  if not found then return jsonb_build_object('status', 'empty'); end if;
  return jsonb_build_object('status', 'ok', 'payload', row.payload,
    'updatedAt', to_char(row.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'canReply', p_kind = 'google_profile'
      and nohut_private.authorize(uid, sid, p_device_id, p_client, 'reviews.reply', p_permission_version) = 'ok');
end $$;
revoke all on function public.nohut_owner_projection_view(uuid, text, bigint, text) from public, anon, service_role;
grant execute on function public.nohut_owner_projection_view(uuid, text, bigint, text) to authenticated;

do $mig$
declare def text; n int; patch record;
begin
  for patch in select * from (values
    ('nohut_private.command_line(jsonb)',
     '(p->>''productId'')::bigint<0 or p ?|',
     '((p->>''productId'')::bigint<0 and (p->>''productId'')::bigint not between -2147583647 and -100000) or p ?|'),
    ('nohut_private.enqueue_command(uuid,uuid,uuid,text,bigint,uuid,text,text)',
     E'    when ''google_review_reply'' then ''reviews.reply''\n',
     E'    when ''google_review_reply'' then ''reviews.reply''\n    when ''print_account'' then ''receipts.print''\n'),
    ('nohut_private.enqueue_command(uuid,uuid,uuid,text,bigint,uuid,text,text)',
     'where key <> ''time'')', 'where key not in (''time'', ''name'', ''accountOrderId''))'),
    ('nohut_private.enqueue_command(uuid,uuid,uuid,text,bigint,uuid,text,text)',
     'in (''clock_in_out'',''retry_print'',', 'in (''print_account'',''clock_in_out'',''retry_print'','),
    ('nohut_private.validate_command_payload(text,jsonb)',
     'command_shape(p->''customer'',''{}'',''{"time":"string"}'');',
     E'command_shape(p->''customer'',''{}'',''{"time":"string","name":"string","accountOrderId":"integer"}'');\n      if length(coalesce(p->''customer''->>''name'', '''')) > 80 or p->''customer''->>''name'' ~ ''[[:cntrl:]]''\n        or (p->''customer'' ? ''accountOrderId'' and (p->''customer''->>''accountOrderId'')::bigint < 1) then\n        raise exception ''invalid customer'' using errcode = ''22023''; end if;'),
    ('nohut_private.validate_command_payload(text,jsonb)',
     E'  elsif p_action = ''google_review_reply'' then\n',
     E'  elsif p_action = ''print_account'' then\n    required_fields := ''{"orderId":"integer","expectedDueCents":"integer"}'';\n  elsif p_action = ''google_review_reply'' then\n')
  ) v(fn, anchor, replacement)
  loop
    def := pg_get_functiondef(patch.fn::regprocedure);
    n := (length(def) - length(replace(def, patch.anchor, ''))) / length(patch.anchor);
    if n <> 1 then raise exception 'anchor for % found % times: %', patch.fn, n, patch.anchor; end if;
    execute replace(def, patch.anchor, patch.replacement);
  end loop;
end $mig$;
