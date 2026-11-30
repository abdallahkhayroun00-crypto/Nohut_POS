-- Legacy detailed purchases have no subtotal/discount fields. Accept only
-- when the unchanged recorded total equals exact rounded quantity * unit
-- price. No inferred discount, no data rewrite, no change to explicit
-- subtotal validation, quick purchases, ACL, or staged manifest.
do $migration$
declare
  ddl text;
  anchor constant text := 'elsif (data->>''subtotal_kurus'')::numeric is distinct from round';
  replacement constant text := $patch$elsif data->>'record_type'='detailed'
        and data->>'subtotal_kurus' is null and data->>'discount_kurus' is null
        and data->>'quantity_milli' is not null and data->>'unit_price_kurus' is not null
        and (data->>'total_kurus')::numeric =
          round((data->>'quantity_milli')::numeric*(data->>'unit_price_kurus')::numeric/1000) then
        null; -- Verified legacy purchase: preserve absent metadata and exact recorded total.
      elsif (data->>'subtotal_kurus')::numeric is distinct from round$patch$;
begin
  select pg_get_functiondef('nohut_private.apply_typed_projection(uuid,bigint,text,jsonb)'::regprocedure) into ddl;
  if position(replacement in ddl)>0 then return; end if;
  if (length(ddl)-length(replace(ddl,anchor,'')))/length(anchor)<>1 then
    raise exception 'legacy purchase compatibility patch: unexpected function definition';
  end if;
  execute replace(ddl,anchor,replacement);
end $migration$;
