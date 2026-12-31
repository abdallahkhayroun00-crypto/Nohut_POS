-- REVIEW ONLY: generate the migration with the Supabase CLI before applying.
-- Preserve the existing authorized ledger read and the existing strict delete route.
do $patch$
declare
  f text := pg_get_functiondef('public.nohut_owner_orders_view(uuid,text,bigint,date,date)'::regprocedure);
  before text;
begin
  before := f;
  f := replace(f, 'rid uuid;', 'rid uuid;
  del_rev bigint;
  del_epoch uuid;');
  if f = before then raise exception 'ledger declaration drift'; end if;
  before := f;
  f := replace(f, 'select restaurant_id into rid from nohut_private.app_users where user_id = uid;',
    $body$select restaurant_id into rid from nohut_private.app_users where user_id = uid;
  if nohut_private.authorize(uid, nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
      p_device_id, p_client, 'orders.edit', p_permission_version) = 'ok' then
    select c.last_acked_revision, c.authority_epoch into del_rev, del_epoch
      from nohut_private.sync_checkpoints c
      join nohut_private.authority_epochs a on a.restaurant_id=c.restaurant_id
        and a.authority_epoch=c.authority_epoch and a.retired_at is null
      where c.restaurant_id=rid and c.last_acked_revision>0
        and (select count(*) from nohut_private.authority_epochs x
          where x.restaurant_id=rid and x.retired_at is null)=1
        and exists(select 1 from nohut_private.sync_migrations m where m.restaurant_id=rid
          and m.authority_epoch=c.authority_epoch and m.status='active');
  end if;$body$);
  if f = before then raise exception 'ledger authorization drift'; end if;
  before := f;
  f := replace(f, '''id'', q.order_id, ''channel'', q.channel,',
    $body$'id', q.order_id, 'channel', q.channel,
        'localOrderId', case when del_rev is not null and q.channel in ('masa','gel_al')
          and q.source_revision <= del_rev and q.local_order_id ~ '^[1-9][0-9]{0,8}$' then q.local_order_id::bigint end,
        'deleteRevision', case when del_rev is not null and q.channel in ('masa','gel_al')
          and q.source_revision <= del_rev and q.local_order_id ~ '^[1-9][0-9]{0,8}$' then del_rev end,
        'deleteEpoch', case when del_rev is not null and q.channel in ('masa','gel_al')
          and q.source_revision <= del_rev and q.local_order_id ~ '^[1-9][0-9]{0,8}$' then del_epoch end,$body$);
  if f = before then raise exception 'ledger output drift'; end if;
  before := f;
  f := replace(f, 'select o.order_id, o.channel, o.daily_number,',
    'select o.order_id, o.local_order_id, o.source_revision, o.channel, o.daily_number,');
  if f = before then raise exception 'ledger source drift'; end if;
  execute f;
end $patch$;

do $patch$
declare
  f text := pg_get_functiondef('nohut_private.validate_command_payload(text,jsonb)'::regprocedure);
  before text := f;
begin
  f := replace(f, $old$required_fields := required_fields || '{"confirmed":"boolean","reason":"string"}';$old$,
    $new$required_fields := required_fields || '{"confirmed":"boolean","reason":"string"}';
        optional_fields := '{"expectedAuthorityEpoch":"string"}';
        if p ? 'expectedAuthorityEpoch' and (
          coalesce(p->>'expectedAuthorityEpoch','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
          or coalesce((p->>'expectedRevision')::bigint,0)<=0) then
          raise exception 'invalid delete snapshot' using errcode='22023';
        end if;$new$);
  if f = before then raise exception 'delete command shape drift'; end if;
  execute f;
end $patch$;

-- Day summary notification uses the payment rows themselves; archived order
-- payments remain as audit evidence and must not contribute to today's cash/card.
do $patch$
declare
  f text := pg_get_functiondef('nohut_private.day_summary(uuid,date)'::regprocedure);
  old_def text := f;
begin
  f := replace(f, $old$from nohut_private.payments
     where restaurant_id = p_restaurant and deleted_at is null and not reversed$old$,
    $new$from nohut_private.payments p
     where p.restaurant_id = p_restaurant and p.deleted_at is null and not p.reversed
       and exists(select 1 from nohut_private.orders o
         where o.restaurant_id=p.restaurant_id and o.order_id=p.order_id and o.deleted_at is null)$new$);
  if f = old_def then raise exception 'day summary payment filter drift'; end if;
  execute f;
end $patch$;
