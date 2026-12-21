-- Owner 2026-12-21: "Mesai Aktar" on the Windows POS (PR 165) wrote its audit
-- entries with byId null and, for newly added rows, a creation entry whose
-- "before" interval is empty. apply_shift_projection refused them
-- ("invalid correction fields"), so Windows sync stopped at those events.
-- Pending outbox events are immutable, so the server accepts exactly these
-- two frozen shapes and nothing wider:
--  * byId null only with the label 'Yönetici (Windows POS)'; the actor is
--    the restaurant's active owner account's employee.
--  * an empty "before" only as the first entry of a byId-null row; it is
--    stored as before = after (a creation, not a change of hours).
-- Newer Windows builds send the owner's employee id and no creation entry.
do $patch$
declare
  f text;
  a_by text := E'        or jsonb_typeof(correction->''byId'') is distinct from ''number''\n'
            || E'        or coalesce(correction->>''byId'','''') !~ ''^[1-9][0-9]*$''\n';
  a_actor text := E'      select employee_id into aid from nohut_private.employee_source_ids where restaurant_id=p_restaurant and local_id=(correction->>''byId'')::bigint;\n';
  a_break text := E'      bb:=nohut_private.shift_break(correction->''before''->''breakMinutes''); ab:=nohut_private.shift_break(correction->''after''->''breakMinutes'');\n';
  a_after text := E'      ast:=nohut_private.shift_timestamp(correction->''after''->''start''); ae:=nohut_private.shift_timestamp(correction->''after''->''end'');\n';
  created text := E'correction->''byId''=''null''::jsonb and idx=0 and correction->''before''->''start''=''null''::jsonb and correction->''before''->''end''=''null''::jsonb';
begin
  f := pg_get_functiondef('nohut_private.apply_shift_projection(uuid, bigint, jsonb)'::regprocedure);
  if position('Yönetici (Windows POS)' in f) > 0 then return; end if;
  if position(a_by in f) = 0 or position(a_actor in f) = 0
    or position(a_break in f) = 0 or position(a_after in f) = 0 then
    raise exception 'apply_shift_projection anchor not found';
  end if;
  f := replace(f, a_by,
       E'        or not ((jsonb_typeof(correction->''byId'')=''number'' and coalesce(correction->>''byId'','''') ~ ''^[1-9][0-9]*$'')\n'
    || E'          or (correction->''byId''=''null''::jsonb and correction->>''by''=''Yönetici (Windows POS)''))\n');
  f := replace(f, a_actor,
       E'      if correction->''byId''=''null''::jsonb then\n'
    || E'        select s.employee_id into aid from nohut_private.app_users u\n'
    || E'          join nohut_private.employee_source_ids s on s.restaurant_id=u.restaurant_id and s.local_id=u.pos_employee_id\n'
    || E'          where u.restaurant_id=p_restaurant and u.is_owner and u.active order by u.created_at limit 1;\n'
    || E'      else\n'
    || '  ' || a_actor
    || E'      end if;\n');
  f := replace(f, a_break,
       E'      ab:=nohut_private.shift_break(correction->''after''->''breakMinutes'');\n'
    || E'      if ' || created || E' then bb:=ab;\n'
    || E'      else bb:=nohut_private.shift_break(correction->''before''->''breakMinutes''); end if;\n');
  f := replace(f, a_after, a_after
    || E'      if ' || created || E' then bs:=ast; be:=ae; end if;\n');
  execute f;
end $patch$;

revoke all on function nohut_private.apply_shift_projection(uuid, bigint, jsonb) from public, anon, authenticated, service_role;
