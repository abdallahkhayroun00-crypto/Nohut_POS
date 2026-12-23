-- Owner 2026-12-24: "Teslim Edildi" on the phones never reached Nohut POS. The
-- app sends the new state with the action, and this check refused the field
-- ("unknown command field"). Only the function changes, no data.
do $do$
declare
  def text := pg_get_functiondef('nohut_private.validate_command_payload(text,jsonb)'::regprocedure);
  old constant text := $q$when 'mark_delivered' then if action is distinct from 'status' then raise exception 'action mismatch' using errcode = '22023'; end if;$q$;
begin
  if (length(def) - length(replace(def, old, ''))) / length(old) <> 1 then
    raise exception 'validate_command_payload changed; review this migration';
  end if;
  execute replace(def, old, old || $q$
        if p ? 'status' and p->>'status' is distinct from 'Teslim Edildi' then raise exception 'invalid status' using errcode = '22023'; end if;
        optional_fields := '{"status":"string"}';$q$);
end $do$;
