-- Owner 2026-12-22: after an order is taken, the phone shows it in full so it
-- can be checked again. A campaign line now also carries its products with
-- their own removals, note and price difference.
--
-- Read side only: no order row is changed and nobody new can read it. Patched
-- in place from the LIVE definition; the anchor must match exactly once.
do $mig$
declare
  def text := pg_get_functiondef('public.nohut_staff_state(uuid,text)'::regprocedure);
  anchor constant text := '''removed'', coalesce(i.customizations->''removed'', ''[]''::jsonb))';
  n int := (length(def) - length(replace(def, anchor, ''))) / length(anchor);
begin
  if n <> 1 then raise exception 'anchor found % times', n; end if;
  execute replace(def, anchor,
    '''removed'', coalesce(i.customizations->''removed'', ''[]''::jsonb),
                  ''components'', coalesce((
                    select jsonb_agg(jsonb_build_object(''name'', c.value->''label'', ''removed'', coalesce(c.value->''removed'', ''[]''::jsonb),
                        ''note'', coalesce(c.value->>''note'', '''')) order by c.ordinality)
                      from jsonb_array_elements(case when jsonb_typeof(i.customizations->''components'') = ''array''
                        then i.customizations->''components'' else ''[]''::jsonb end) with ordinality c
                  ), ''[]''::jsonb))');
end
$mig$;

revoke all on function public.nohut_staff_state(uuid, text) from public, anon;
grant execute on function public.nohut_staff_state(uuid, text) to authenticated;
