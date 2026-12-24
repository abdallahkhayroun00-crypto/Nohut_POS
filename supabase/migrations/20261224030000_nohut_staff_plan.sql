-- Owner 2026-12-24: the team plans each other's Vardiya from the phone, a
-- Yönetici and an employee alike. Two commands of their own (staff_plan_save,
-- staff_plan_cancel) that name the employee; they need the right to plan
-- (shifts.self), and the command says who planned it.
-- The checks of plan_save / plan_cancel stay as they are. Only functions and
-- the time limit of the queue change, no data.
do $do$
declare
  f text;
  -- (function, text that must occur once, its replacement)
  c text[];
  edits constant text[] := array[
    ['nohut_private.enqueue_command(uuid,uuid,uuid,text,bigint,uuid,text,text)',
     $q$    when 'plan_save' then 'shifts.self'$q$,
     $q$    when 'plan_save' then 'shifts.self'
    when 'staff_plan_save' then 'shifts.self'
    when 'staff_plan_cancel' then 'shifts.self'$q$],
    ['nohut_private.validate_command_payload(text,jsonb)',
     $q$  if p_action in ('create_order', 'add_order_items') then
    required_fields$q$,
     $q$  if p_action in ('staff_plan_save', 'staff_plan_cancel') then
    if jsonb_typeof(p->'employeeId') is distinct from 'number' or p->>'employeeId' !~ '^[1-9][0-9]{0,8}$' then
      raise exception 'invalid employee' using errcode = '22023';
    end if;
    perform nohut_private.validate_command_payload(substr(p_action, 7), p - 'employeeId');
    return;
  end if;
  if p_action in ('create_order', 'add_order_items') then
    required_fields$q$],
    ['nohut_private.waits_for_pos(text)', $q$'plan_save', $q$, $q$'plan_save', 'staff_plan_save', 'staff_plan_cancel', $q$],
    -- The plans somebody else wrote, under the employee they are for.
    ['public.nohut_team_week_view(uuid,text,bigint,date)',
     $q$select c.envelope->>'actor_user_id' as actor,$q$,
     $q$select c.envelope->>'actor_user_id' as actor,
             case when c.envelope->>'action_type' like 'staff_plan%' then c.envelope->'payload'->>'employeeId' end as person,$q$],
    ['public.nohut_team_week_view(uuid,text,bigint,date)',
     $q$in ('plan_save', 'plan_cancel', 'plan_copy_week')$q$,
     $q$in ('plan_save', 'plan_cancel', 'plan_copy_week', 'staff_plan_save', 'staff_plan_cancel')$q$],
    ['public.nohut_team_week_view(uuid,text,bigint,date)',
     $q$where w.actor = e.user_id::text)$q$,
     $q$where case when w.person is null then w.actor = e.user_id::text else w.person = e.local_id::text end)$q$],
    -- And in the employee's own week, while Nohut POS has not taken them.
    ['public.nohut_work_writes(uuid,text,bigint)',
     $q$'plan_copy_week', 'week_submit'))$q$,
     $q$'plan_copy_week', 'week_submit')
    union all
    select c.request_id, c.issued_at, c.envelope->'payload', null, nohut_private.not_uploaded(c.restaurant_id, c.authority_epoch, c.result), c.state
      from nohut_private.commands c join nohut_private.app_users u on u.user_id = uid and u.restaurant_id = c.restaurant_id
     where c.envelope->>'action_type' in ('staff_plan_save', 'staff_plan_cancel') and c.envelope->'payload'->>'employeeId' = u.pos_employee_id::text
       and c.issued_at > now() - interval '7 days' and (c.state = 'confirmed' or c.state in ('pending', 'processing') and c.expires_at > now()))$q$]
  ];
begin
  foreach c slice 1 in array edits loop
    f := pg_get_functiondef(c[1]::regprocedure);
    if (length(f) - length(replace(f, c[2], ''))) / length(c[2]) <> 1 then
      raise exception '% changed; review this migration', c[1];
    end if;
    execute replace(f, c[2], c[3]);
  end loop;

  select pg_get_constraintdef(oid) into strict f from pg_constraint
    where conrelid = 'nohut_private.commands'::regclass and conname = 'commands_check';
  if (length(f) - length(replace(f, $q$'plan_save'::text$q$, ''))) / length($q$'plan_save'::text$q$) <> 1 then
    raise exception 'commands_check changed; review this migration';
  end if;
  alter table nohut_private.commands drop constraint commands_check;
  execute 'alter table nohut_private.commands add constraint commands_check '
    || replace(f, $q$'plan_save'::text$q$, $q$'plan_save'::text, 'staff_plan_save'::text, 'staff_plan_cancel'::text$q$);
end $do$;
