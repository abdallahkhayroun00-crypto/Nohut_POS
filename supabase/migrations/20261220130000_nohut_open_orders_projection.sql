-- Open tables in the cloud apps showed every historical paid table (157 rows,
-- "Masa —"). Two causes, both read-side only:
--  1. Windows closed tables with closed=true but no closedAt (fixed in the POS
--     now), so closed_at stayed null while status='closed' was synced. The open
--     projections only looked at closed_at.
--  2. Windows syncs table labels as 'Masa 3'; the projections parsed '^[0-9]+$'.
-- Also: pending device requests older than one day were hidden from Talepler
-- but still counted toward the pending cap, so they could never be rejected.
-- Gel-Al from the phone may carry serviceMode Paket/Yerinde (Windows already
-- supports it); customer contact still never crosses the cloud queue.
--
-- Read predicates only. No order, payment or account row is changed or deleted.
-- Each function is patched in place from its LIVE definition with anchors that
-- must match exactly once, so no newer change to these functions is lost.
do $mig$
declare
  def text;
  n int;
  patch record;
begin
  for patch in
    select * from (values
      ('public.nohut_staff_state(uuid,text)',
       'and o.deleted_at is null and o.closed_at is null and not o.cancelled',
       'and o.deleted_at is null and o.closed_at is null and o.status <> ''closed'' and not o.table_released and not o.cancelled'),
      ('public.nohut_staff_state(uuid,text)',
       '''table'', case when t.label ~ ''^[0-9]+$'' then t.label::int else null end',
       '''table'', case when t.label ~ ''^(Masa )?[0-9]+$'' then regexp_replace(t.label, ''^Masa '', '''')::int else null end'),
      ('public.nohut_owner_overview(uuid,text,date)',
       'select o.order_id, o.opened_at, o.channel, o.closed_at, o.cancelled,',
       'select o.order_id, o.opened_at, o.channel, o.closed_at, o.cancelled, o.status, o.table_released,'),
      ('public.nohut_owner_overview(uuid,text,date)',
       '''table'', case when o.table_label ~ ''^[0-9]+$'' then o.table_label::int else null end',
       '''table'', case when o.table_label ~ ''^(Masa )?[0-9]+$'' then regexp_replace(o.table_label, ''^Masa '', '''')::int else null end'),
      ('public.nohut_owner_overview(uuid,text,date)',
       '''closed'', o.closed_at is not null,',
       '''closed'', (o.closed_at is not null or o.status = ''closed''),'),
      ('public.nohut_owner_overview(uuid,text,date)',
       'filter (where not cancelled and closed_at is null and channel in (''masa'', ''gel_al''))',
       'filter (where not cancelled and closed_at is null and status <> ''closed'' and not table_released and channel in (''masa'', ''gel_al''))'),
      ('nohut_private.link_pending(uuid)',
       E'and r.state = ''pending''\n     and r.requested_at > now() - interval ''1 day''',
       'and r.state = ''pending'''),
      ('nohut_private.validate_command_payload(text,jsonb)',
       'optional_fields := ''{"table":"nullable_integer","pickupChannel":"string","customer":"object","expectedTableOrderId":"nullable_integer"}'';',
       'optional_fields := ''{"table":"nullable_integer","pickupChannel":"string","customer":"object","expectedTableOrderId":"nullable_integer","serviceMode":"string"}'';'),
      ('nohut_private.validate_command_payload(text,jsonb)',
       'if p ? ''pickupChannel'' and p->>''pickupChannel'' not in (''Tezgahtan'',''Telefon'') then raise exception ''invalid pickup channel'' using errcode = ''22023''; end if;',
       'if p ? ''pickupChannel'' and p->>''pickupChannel'' not in (''Tezgahtan'',''Telefon'') then raise exception ''invalid pickup channel'' using errcode = ''22023''; end if;
    if p ? ''serviceMode'' and (p->>''source'' <> ''Gel-Al'' or p->>''serviceMode'' not in (''Paket'',''Yerinde'')) then raise exception ''invalid service mode'' using errcode = ''22023''; end if;')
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

-- CREATE OR REPLACE keeps grants; restate them so the intent is explicit.
revoke all on function public.nohut_staff_state(uuid, text) from public, anon;
grant execute on function public.nohut_staff_state(uuid, text) to authenticated;
revoke all on function public.nohut_owner_overview(uuid, text, date) from public, anon;
grant execute on function public.nohut_owner_overview(uuid, text, date) to authenticated;
revoke all on function nohut_private.link_pending(uuid) from public, anon, authenticated;
