-- Incident #104: review candidate. Apply only on disposable CI until approved.
-- Preserve existing function definition, ownership, grants and validation.
-- Only canonicalize timestamps produced by PostgreSQL for retained tombstones.
begin;
do $repair$
declare def text;
  old_expr constant text := $old$coalesce(omitted.body->>'deleted_at',p->>'source_updated_at')$old$;
  new_expr constant text := $new$case when omitted.body->>'deleted_at' is null then p->>'source_updated_at'
        else to_char((omitted.body->>'deleted_at')::timestamptz at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"') end$new$;
begin
  select pg_get_functiondef('nohut_private.apply_typed_order(uuid,bigint,text,jsonb)'::regprocedure) into strict def;
  if strpos(def,new_expr)>0 then return; end if;
  if (length(def)-length(replace(def,old_expr,'')))/length(old_expr) <> 1 then
    raise exception 'order tombstone patch anchor changed; review required';
  end if;
  execute replace(def,old_expr,new_expr);
end $repair$;
commit;
