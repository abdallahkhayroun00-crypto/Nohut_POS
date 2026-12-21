-- Yönetici in the cloud apps works like the POS (owner 2026-12-21):
--  1. Market Fiyat Takibi and Google İşletme Profili were empty in the cloud.
--     Nohut POS now reports two read models: the tracked market products and
--     the Google profile with recent reviews (no reviewer identity).
--  2. A Yönetici with reviews.reply may answer a Google review from the phone:
--     command google_review_reply, executed by Nohut POS (it holds the Google
--     sign-in; no Google credential ever reaches the cloud).
--
-- New table + RPCs only. No order, payment, shift or employee row is read,
-- changed or deleted. Two command functions are patched in place from their
-- LIVE definitions with anchors that must match exactly once.

create table if not exists nohut_private.owner_projections (
  restaurant_id uuid not null references nohut_private.restaurants(restaurant_id) on delete cascade,
  kind text not null check (kind in ('market_prices', 'google_profile')),
  payload jsonb not null check (jsonb_typeof(payload) = 'object'),
  source_revision bigint,
  updated_at timestamptz not null default now(),
  primary key (restaurant_id, kind)
);
alter table nohut_private.owner_projections enable row level security;
alter table nohut_private.owner_projections force row level security;
revoke all on table nohut_private.owner_projections from public, anon, authenticated, service_role;
drop policy if exists owner_projections_owner on nohut_private.owner_projections;
create policy owner_projections_owner on nohut_private.owner_projections
  for all to current_user using (true) with check (true);

create or replace function public.nohut_agent_report_owner_projection(p_token text, p_kind text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ag nohut_private.windows_agents;
begin
  ag := nohut_private.authenticate_windows_agent(p_token);
  if p_kind not in ('market_prices', 'google_profile') or p_payload is null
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
  op text := case p_kind when 'market_prices' then 'dashboard.view' when 'google_profile' then 'google.view' end;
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
declare
  def text;
  n int;
  patch record;
begin
  for patch in
    select * from (values
      ('nohut_private.enqueue_command(uuid,uuid,uuid,text,bigint,uuid,text,text)',
       E'    when ''set_product_sale'' then ''menu.stock.toggle''\n',
       E'    when ''set_product_sale'' then ''menu.stock.toggle''\n    when ''google_review_reply'' then ''reviews.reply''\n'),
      ('nohut_private.validate_command_payload(text,jsonb)',
       E'  elsif p_action = ''set_product_sale'' then\n',
       E'  elsif p_action = ''google_review_reply'' then\n    required_fields := ''{"reviewId":"string","comment":"string","confirmed":"boolean"}'';\n    if (p->>''confirmed'') is distinct from ''true'' or length(btrim(coalesce(p->>''comment'', ''''))) not between 1 and 4096\n      or length(coalesce(p->>''reviewId'', '''')) not between 1 and 300 then\n      raise exception ''invalid review reply'' using errcode = ''22023'';\n    end if;\n  elsif p_action = ''set_product_sale'' then\n')
    ) v(fn, anchor, replacement)
  loop
    def := pg_get_functiondef(patch.fn::regprocedure);
    n := (length(def) - length(replace(def, patch.anchor, ''))) / length(patch.anchor);
    if n <> 1 then
      raise exception 'anchor for % found % times: %', patch.fn, n, patch.anchor;
    end if;
    execute replace(def, patch.anchor, patch.replacement);
  end loop;
end
$mig$;
