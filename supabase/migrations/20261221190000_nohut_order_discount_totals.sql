-- Owner 2026-12-21: a Masa / Gel-Al order with an İndirim (percent discount)
-- stopped Windows sync ("Windows order totals mismatch"): the cloud summed
-- the lines but the POS total is lines − discount. Windows does not send the
-- discount as a field; it is in the order's audit trail, written by the only
-- discount path (operations.dart applyDiscount):
--   "HH:MM · <by> — İndirim %<p> · <reason>"   or   "… — İndirim kaldırıldı".
-- The last such event sets the percent; the expected total is
-- gross − round(gross × p / 100), exactly orderDiscountCents on Windows.
do $patch$
declare
  f text;
  anchor text := E'  if (head->>''cancelled'')::boolean then total:=0; end if;\n';
begin
  f := pg_get_functiondef('nohut_private.apply_typed_order'::regproc);
  if position('İndirim' in f) > 0 then return; end if;
  if position(anchor in f) = 0 then raise exception 'apply_typed_order anchor not found'; end if;
  f := replace(f, anchor,
       E'  total := total - coalesce((\n'
    || E'    select round(total * least((regexp_match(last.m, '' — İndirim %([0-9]{1,3}) · ''))[1]::numeric, 100) / 100)\n'
    || E'    from (select e.x->''data''->>''message'' m from jsonb_array_elements(p->''rows'') with ordinality e(x, o)\n'
    || E'      where e.x->>''table''=''order_events''\n'
    || E'        and e.x->''data''->>''message'' ~ '' — İndirim (%[0-9]{1,3} · |kaldırıldı$)''\n'
    || E'      order by e.o desc limit 1) last\n'
    || E'    where last.m ~ '' — İndirim %[0-9]{1,3} · ''), 0);\n'
    || anchor);
  execute f;
end $patch$;
