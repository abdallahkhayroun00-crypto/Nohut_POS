-- REVIEW ONLY. Apply after current migrations, reference executor and
-- session-adapter.sql in disposable CI. No production migrations or grants.
-- Read the existing canonical projection tables without copying identifiers
-- or replacing historical order, item or payment rows.
create function nohut_v7_review.canonical_tables_session(
 p_device uuid,p_permission_version bigint,p_generation bigint)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare ctx record;
begin
 select * into strict ctx from nohut_v7_review.session_context(
   p_device,p_permission_version,p_generation,'tables.view');
 return jsonb_build_object('status','ok','generation',p_generation,'tables',
   (select coalesce(jsonb_agg(jsonb_build_object(
     'table_id',t.table_id,'label',t.label,'version',t.entity_version,
     'orders',(select coalesce(jsonb_agg(jsonb_build_object(
       'order_id',o.order_id,'version',o.entity_version,'business_day',o.business_day,
       'daily_number',o.daily_number,'service_status',o.service_status,
       'total_kurus',o.total_kurus,'paid_kurus',o.paid_kurus,'due_kurus',o.due_kurus)
       order by o.opened_at,o.order_id),'[]'::jsonb)
       from nohut_private.orders o where o.restaurant_id=ctx.tenant_id
       and o.table_id=t.table_id and o.channel='masa' and o.deleted_at is null
       and o.closed_at is null and not o.cancelled and not o.table_released))
     order by t.label,t.table_id),'[]'::jsonb)
    from nohut_private.pos_tables t where t.restaurant_id=ctx.tenant_id and t.deleted_at is null));
end $$;

create function nohut_v7_review.canonical_menu_session(
 p_device uuid,p_permission_version bigint,p_generation bigint)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare ctx record;
begin
 select * into strict ctx from nohut_v7_review.session_context(
   p_device,p_permission_version,p_generation,'menu.view');
 return jsonb_build_object('status','ok','generation',p_generation,'products',
   (select coalesce(jsonb_agg(jsonb_build_object(
      'product_id',p.product_id,'product_version_id',v.product_version_id,
      'label',v.label_tr,'price_kurus',v.price_kurus,'category',v.category_key,
      'available',v.available,'internal_only',v.internal_only)
      order by p.product_id),'[]'::jsonb)
    from nohut_private.products p join nohut_private.product_versions v
      on v.restaurant_id=p.restaurant_id and v.product_id=p.product_id
      and v.product_version_id=p.current_version_id
    where p.restaurant_id=ctx.tenant_id and p.deleted_at is null
      and v.deleted_at is null and v.active));
end $$;

-- Owner-operated migration inventory. Private invoker, not client API.
-- A versioned fingerprint covers every row (including deleted/void history)
-- in this limited order/catalog/cash scope. No financial or personal row
-- payloads leave the database. Run on a consistent snapshot for comparison.
create function nohut_v7_review.canonical_inventory(p_tenant uuid)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare
 n text; cnt bigint; digest text; tables jsonb:='{}'::jsonb;
 checks jsonb; totals jsonb;
begin
 if not exists(select 1 from nohut_private.restaurants where restaurant_id=p_tenant) then
   raise exception 'unknown_restaurant' using errcode='22023'; end if;
 foreach n in array array['pos_tables','products','product_versions','orders','order_batches',
   'order_items','order_events','order_line_edits','order_voids','guest_checks',
   'guest_allocations','payments','payment_refunds','payment_guest_allocations',
   'combined_payment_groups','combined_payment_members','terminal_attempts',
   'terminal_attempt_events','cash_sessions','cash_movements'] loop
   -- Fixed internal allowlist, never caller-controlled identifiers.
   -- PostgreSQL jsonb text is the version-specific encoding here; not a
   -- cross-language canonical format. C ordering removes locale variance.
   execute format('select count(*),encode(sha256(convert_to(coalesce(string_agg(h,''''
     order by h collate "C"),''''),''UTF8'')),''hex'') from
     (select encode(sha256(convert_to(to_jsonb(x)::text,''UTF8'')),''hex'') h
      from nohut_private.%I x where restaurant_id=$1) s',n)
     into cnt,digest using p_tenant;
   tables:=tables||jsonb_build_object(n,jsonb_build_object('rows',cnt,'sha256',digest));
 end loop;
 select jsonb_build_object(
   'local_active_order_count',count(*),
   'total_kurus',coalesce(sum(o.total_kurus),0),
   'paid_kurus',coalesce(sum(o.paid_kurus),0),
   'due_kurus',coalesce(sum(o.due_kurus),0))
 into totals from nohut_private.orders o where o.restaurant_id=p_tenant
   and o.channel in ('masa','gel_al') and o.deleted_at is null and not o.cancelled;
 select jsonb_build_object(
   'invalid_local_balance',(select count(*) from nohut_private.orders o
     where o.restaurant_id=p_tenant and o.channel in ('masa','gel_al')
     and o.deleted_at is null and not o.cancelled
     and (o.total_kurus is null or o.paid_kurus>o.total_kurus
       or o.due_kurus<>greatest(o.total_kurus-o.paid_kurus,0))),
   'local_payment_net_mismatch',(select count(*) from nohut_private.orders o
     where o.restaurant_id=p_tenant and o.channel in ('masa','gel_al')
       and o.deleted_at is null and not o.cancelled
       and o.paid_kurus<>(select coalesce(sum(p.net_kurus),0)
         from nohut_private.payments p where p.restaurant_id=o.restaurant_id
         and p.order_id=o.order_id and p.deleted_at is null)),
   'duplicate_active_tables',(select count(*) from (
     select o.table_id from nohut_private.orders o where o.restaurant_id=p_tenant
       and o.channel='masa' and o.deleted_at is null and o.closed_at is null
       and not o.cancelled and not o.table_released and o.table_id is not null
       group by o.table_id having count(*)>1) x),
   'missing_active_table',(select count(*) from nohut_private.orders o
     where o.restaurant_id=p_tenant and o.channel='masa' and o.deleted_at is null
     and o.closed_at is null and not o.cancelled and not o.table_released
     and not exists(select 1 from nohut_private.pos_tables t
       where t.restaurant_id=o.restaurant_id and t.table_id=o.table_id and t.deleted_at is null)),
   'missing_current_product_version',(select count(*) from nohut_private.products p
     where p.restaurant_id=p_tenant and p.deleted_at is null
       and not exists(select 1 from nohut_private.product_versions v
         where v.restaurant_id=p.restaurant_id and v.product_id=p.product_id
         and v.product_version_id=p.current_version_id and v.deleted_at is null)))
 into checks;
 return jsonb_build_object('format','v7-canonical-inventory-pg16-jsonb-v1','tables',tables,
   'local_order_totals',totals,'checks',checks,
   'scope','order_catalog_cash_only','cutover_ready',false);
end $$;
revoke all on function nohut_v7_review.canonical_tables_session(uuid,bigint,bigint),
 nohut_v7_review.canonical_menu_session(uuid,bigint,bigint),
 nohut_v7_review.canonical_inventory(uuid) from public,anon,authenticated,service_role;
