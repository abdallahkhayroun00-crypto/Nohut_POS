-- Owner 2026-12-24: whoever writes a table or Gel-Al order gets no push about
-- that same order; everybody else still does. Only functions, no data changes.
-- The POS ends the text with the writer: "Toplam 300,00 ₺ · Name" or "Name".
create function nohut_private.alert_is_own(p_category text, p_body text, p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(p_category in ('order.table', 'order.pickup') and x.me <> ''
      and (x.line = x.me or (x.line like 'Toplam %' and right(x.line, length(x.me) + 3) = ' · ' || x.me)), false)
    from (select btrim(coalesce(nohut_private.staff_profile_json(p_user)->>'name', '')) as me,
      btrim(regexp_replace(btrim(coalesce(p_body, ''), E' \n\r\t'), '^.*\n', '')) as line) x
$$;
revoke all on function nohut_private.alert_is_own(text, text, uuid) from public, anon, authenticated, service_role;

do $do$
declare
  def text := pg_get_functiondef('nohut_private.app_push_claim(uuid)'::regprocedure);
  old constant text := 'where s.client = any(n.allowed_clients)';
begin
  if (length(def) - length(replace(def, old, ''))) / length(old) <> 1 then
    raise exception 'app_push_claim changed; review this migration';
  end if;
  execute replace(def, old, old || E'\n     and not nohut_private.alert_is_own(n.category, n.body, u.user_id)');
end $do$;
