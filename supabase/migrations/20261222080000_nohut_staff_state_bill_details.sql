-- Owner 2026-12-22: taking payment on a phone must work like Nohut POS. The
-- phone needs to see which products are already shared between people (so a
-- paid product is not offered twice) and a line's note and removed
-- ingredients (so correcting a quantity keeps them).
--
-- Read side only: no order or payment row is read by anyone new, changed or
-- deleted. Patched in place from the LIVE definition; each anchor must match
-- exactly once.
do $mig$
declare
  def text;
  n int;
  patch record;
begin
  for patch in
    select * from (values
      ('''voided'', i.voided, ''correction'', i.correction)',
       '''voided'', i.voided, ''correction'', i.correction,
                  ''note'', coalesce(i.customizations->>''note'', ''''),
                  ''removed'', coalesce(i.customizations->''removed'', ''[]''::jsonb))'),
      ('''balanceCents'', g.balance_kurus) order by g.local_id)',
       '''balanceCents'', g.balance_kurus,
            ''allocations'', coalesce((
              select jsonb_agg(jsonb_build_object(''key'', a.local_line_key, ''cents'', a.amount_kurus) order by a.allocation_id)
                from nohut_private.guest_allocations a
               where a.restaurant_id = g.restaurant_id and a.order_id = g.order_id and a.guest_id = g.guest_id and a.deleted_at is null
            ), ''[]''::jsonb)) order by g.local_id)')
    ) v(anchor, replacement)
  loop
    def := pg_get_functiondef('public.nohut_staff_state(uuid,text)'::regprocedure);
    n := (length(def) - length(replace(def, patch.anchor, ''))) / length(patch.anchor);
    if n <> 1 then
      raise exception 'anchor found % times: %', n, patch.anchor;
    end if;
    execute replace(def, patch.anchor, patch.replacement);
  end loop;
end
$mig$;

revoke all on function public.nohut_staff_state(uuid, text) from public, anon;
grant execute on function public.nohut_staff_state(uuid, text) to authenticated;
