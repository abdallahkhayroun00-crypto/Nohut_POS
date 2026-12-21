-- Owner 2026-12-22: an alert must say what was ordered, how many and the
-- notes, not only the order number. Same text layout as Nohut POS
-- (order_alert_text.dart). Only the text of NEW alerts changes.
create function nohut_private.order_alert_text(o jsonb) returns text
language sql stable set search_path = '' as $$
  select left(concat_ws(E'\n',
    (select string_agg(concat_ws(E'\n',
        coalesce(l.v->>'qty', '1') || '× ' || left(coalesce(nullif(l.v->>'name', ''), 'Ürün'), 60),
        (select '– ' || left(string_agg(x, ', '), 120) from jsonb_array_elements_text(coalesce(l.v->'options', '[]')) x),
        (select '– Ekstra: ' || left(string_agg(x, ', '), 120) from jsonb_array_elements_text(coalesce(l.v->'extras', '[]')) x),
        (select '– Çıkar: ' || left(string_agg(x, ', '), 120) from jsonb_array_elements_text(coalesce(l.v->'removed', '[]')) x)), E'\n' order by l.n)
      from jsonb_array_elements(coalesce(o->'lines', '[]')) with ordinality l(v, n) where l.n <= 12),
    case when jsonb_array_length(coalesce(o->'lines', '[]')) > 12
      then '+' || (jsonb_array_length(o->'lines') - 12) || ' ürün daha' end,
    'Müşteri notu: ' || nullif(left(regexp_replace(btrim(coalesce(o->>'customerNote', '')), '\s+', ' ', 'g'), 200), ''),
    'Toplam ' || translate(to_char((o->>'totalCents')::bigint / 100.0, 'FM999,999,990.00'), ',.', '.,') || ' ₺ · '
      || case when (o->>'pickup')::boolean then 'Gel-Al' else 'Teslimat' end), 950)
$$;
revoke all on function nohut_private.order_alert_text(jsonb) from public, anon, authenticated, service_role;

do $mig$
declare
  def text;
  n int;
  patch record;
begin
  for patch in
    select * from (values
      ($a$'' as body, (o->>'createdAt')::timestamptz as at$a$,
       $a$coalesce(nohut_private.order_alert_text(o), '') as body, (o->>'createdAt')::timestamptz as at$a$),
      ($a$|| left(coalesce(r->>'comment', ''), 120)),$a$,
       $a$|| left(coalesce(r->>'comment', ''), 400)
             || case when jsonb_typeof(r->'products') = 'array' and jsonb_array_length(r->'products') > 0
                  then E'\n– ' || left((select string_agg(x, ', ') from jsonb_array_elements_text(r->'products') x), 200) else '' end),$a$)
    ) v(anchor, replacement)
  loop
    def := pg_get_functiondef('public.nohut_trendyol_live_store(uuid,jsonb,jsonb,text)'::regprocedure);
    n := (length(def) - length(replace(def, patch.anchor, ''))) / length(patch.anchor);
    if n <> 1 then
      raise exception 'anchor found % times: %', n, patch.anchor;
    end if;
    execute replace(def, patch.anchor, patch.replacement);
  end loop;
end
$mig$;
