-- Owner 2026-12-20 ("i need full from cloud"): the cloud app can also delete
-- a Mesai record (work_void), delete a Vardiya (plan_cancel), copy last
-- week's Vardiya (plan_copy_week) and send the week (week_submit). Each is a
-- queued command for the Nohut POS, which checks the person, the version and
-- every rule exactly like on the restaurant Wi-Fi. Additive: the two command
-- functions get four more shifts.self actions. Also: today's Mesai may be
-- started with only Başlangıç (end ''), as on Windows since 2026-12-18.
do $patch$
declare
  f text;
  anchor text;
begin
  -- 1) Permission for the four actions (same as work_save / plan_save).
  f := pg_get_functiondef('nohut_private.enqueue_command(uuid, uuid, uuid, text, bigint, uuid, text, text)'::regprocedure);
  anchor := E'    when ''plan_save'' then ''shifts.self''\n';
  if position(anchor in f) = 0 then raise exception 'enqueue_command anchor not found'; end if;
  if position('''week_submit''' in f) = 0 then
    f := replace(f, anchor, anchor
      || E'    when ''work_void'' then ''shifts.self''\n'
      || E'    when ''plan_cancel'' then ''shifts.self''\n'
      || E'    when ''plan_copy_week'' then ''shifts.self''\n'
      || E'    when ''week_submit'' then ''shifts.self''\n');
    execute f;
  end if;

  -- 2) Exact payload shapes.
  f := pg_get_functiondef('nohut_private.validate_command_payload(text, jsonb)'::regprocedure);
  if position('''week_submit''' in f) = 0 then
    anchor := E'  elsif p_action in (''work_save'',''plan_save'') then\n';
    if position(anchor in f) = 0 then raise exception 'validate anchor 1 not found'; end if;
    f := replace(f, anchor,
         E'  elsif p_action = ''work_void'' then\n'
      || E'    if action is distinct from p_action then raise exception ''action mismatch'' using errcode = ''22023''; end if;\n'
      || E'    required_fields := ''{"action":"string","id":"string","expectedUpdatedAt":"string","reason":"string"}'';\n'
      || E'  elsif p_action = ''plan_cancel'' then\n'
      || E'    if action is distinct from p_action then raise exception ''action mismatch'' using errcode = ''22023''; end if;\n'
      || E'    required_fields := ''{"action":"string","id":"string","expectedUpdatedAt":"string"}'';\n'
      || E'  elsif p_action = ''plan_copy_week'' then\n'
      || E'    if action is distinct from p_action then raise exception ''action mismatch'' using errcode = ''22023''; end if;\n'
      || E'    required_fields := ''{"action":"string","fromWeekStart":"string","toWeekStart":"string"}'';\n'
      || E'  elsif p_action = ''week_submit'' then\n'
      || E'    if action is distinct from p_action then raise exception ''action mismatch'' using errcode = ''22023''; end if;\n'
      || E'    required_fields := ''{"action":"string","weekStart":"string"}'';\n'
      || E'    optional_fields := ''{"noWork":"boolean"}'';\n'
      || anchor);
    anchor := E'\n  if p_action = ''payroll_payment'' then\n';
    if position(anchor in f) = 0 then raise exception 'validate anchor 2 not found'; end if;
    f := replace(f, anchor,
         E'\n  if p_action in (''work_void'',''plan_cancel'') and (\n'
      || E'      length(trim(p->>''id'')) not between 1 and 160 or\n'
      || E'      length(trim(p->>''expectedUpdatedAt'')) not between 1 and 80 or\n'
      || E'      (p_action = ''work_void'' and length(trim(p->>''reason'')) not between 1 and 200)) then\n'
      || E'    raise exception ''invalid manual record'' using errcode = ''22023'';\n'
      || E'  end if;\n'
      || E'  if p_action = ''plan_copy_week'' and (p->>''fromWeekStart'' !~ ''^[0-9]{4}-[0-9]{2}-[0-9]{2}$'' or\n'
      || E'      p->>''toWeekStart'' !~ ''^[0-9]{4}-[0-9]{2}-[0-9]{2}$'') then\n'
      || E'    raise exception ''invalid week'' using errcode = ''22023'';\n'
      || E'  end if;\n'
      || E'  if p_action = ''week_submit'' and p->>''weekStart'' !~ ''^[0-9]{4}-[0-9]{2}-[0-9]{2}$'' then\n'
      || E'    raise exception ''invalid week'' using errcode = ''22023'';\n'
      || E'  end if;'
      || anchor);
    anchor := E'    elsif p->>''start'' !~ ''^([01][0-9]|2[0-3]):[0-5][0-9]$'' or\n      p->>''end'' !~ ''^([01][0-9]|2[0-3]):[0-5][0-9]$'' then\n';
    if position(anchor in f) = 0 then raise exception 'validate anchor 3 not found'; end if;
    f := replace(f, anchor,
         E'    elsif p->>''start'' !~ ''^([01][0-9]|2[0-3]):[0-5][0-9]$'' or\n'
      || E'      (p->>''end'' !~ ''^([01][0-9]|2[0-3]):[0-5][0-9]$'' and not (p_action = ''work_save'' and p->>''end'' = '''')) then\n');
    execute f;
  end if;
end
$patch$;
