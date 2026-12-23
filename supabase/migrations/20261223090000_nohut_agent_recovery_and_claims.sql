-- 1. A Windows POS whose local database lost its last seconds (23 Dec 2026)
--    is behind the cloud: its queue numbers were already used. This read tells
--    it what the cloud holds beyond its own last ACK, and returns the phone
--    commands it had already confirmed, so it can apply them again itself.
--    Nothing is changed, deleted or rewound here.
-- 2. The POS slip "Mesai Fişi" also shows what a person paid for the shop.
-- 3. Phones show what a person wrote until the POS copy really has it: hours,
--    salary payments, and the Yönetici team view (owner 2026-12-23: "personnel
--    need to do all without waiting for the kasa"). A confirmed write used to
--    disappear after 10 minutes when the POS could not upload.
begin;

create function public.nohut_agent_recovery(p_token text, p_after_seq bigint, p_after_revision bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  a nohut_private.windows_agents;
  cp nohut_private.sync_checkpoints;
  cmds jsonb;
  txs jsonb;
begin
  a := nohut_private.authenticate_windows_agent(p_token);
  if p_after_seq is null or p_after_seq < 0 or p_after_revision is null or p_after_revision < 0 then
    raise exception 'invalid recovery position' using errcode = '22023';
  end if;
  select * into cp from nohut_private.sync_checkpoints c
   where c.restaurant_id = a.restaurant_id and c.authority_epoch = a.authority_epoch;
  if not found then raise exception 'checkpoint not provisioned' using errcode = '42501'; end if;
  -- The caller's position must be a real transaction boundary of this epoch.
  if not exists (select 1 from nohut_private.sync_transactions t where t.restaurant_id = a.restaurant_id
      and t.authority_epoch = a.authority_epoch and t.last_seq = p_after_seq and t.source_revision = p_after_revision) then
    return jsonb_build_object('status', 'unknown_position');
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('revision', t.source_revision, 'first_seq', t.first_seq, 'last_seq', t.last_seq)
      order by t.first_seq), '[]'::jsonb) into txs
    from (select * from nohut_private.sync_transactions x where x.restaurant_id = a.restaurant_id
      and x.authority_epoch = a.authority_epoch and x.first_seq > p_after_seq order by x.first_seq limit 201) t;
  select coalesce(jsonb_agg(jsonb_build_object('envelope', c.envelope, 'revision', (c.result->>'revision')::bigint)
      order by (c.result->>'revision')::bigint, c.issued_at), '[]'::jsonb) into cmds
    from (select * from nohut_private.commands q where q.restaurant_id = a.restaurant_id
      and q.authority_epoch = a.authority_epoch and q.state = 'confirmed'
      and jsonb_typeof(q.result->'revision') = 'number' and (q.result->>'revision')::bigint > p_after_revision
      and (q.result->>'revision')::bigint <= cp.last_acked_revision
      order by (q.result->>'revision')::bigint limit 201) c;
  if jsonb_array_length(txs) > 200 or jsonb_array_length(cmds) > 200 then
    return jsonb_build_object('status', 'too_much');
  end if;
  return jsonb_build_object('status', 'ok', 'last_acked_seq', cp.last_acked_seq,
    'last_acked_revision', cp.last_acked_revision, 'transactions', txs, 'commands', cmds);
end $$;

create function public.nohut_agent_staff_claims(p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare a nohut_private.windows_agents;
begin
  a := nohut_private.authenticate_windows_agent(p_token);
  return jsonb_build_object('status', 'ok', 'claims', (
    select coalesce(jsonb_agg(nohut_private.claim_json(c) order by c.spent_on, c.created_at), '[]'::jsonb)
      from nohut_private.staff_claims c
     where c.restaurant_id = a.restaurant_id and c.state = 'open' and c.kind = 'masraf'));
end $$;

-- A command the POS confirmed but whose record has not reached the cloud yet.
create function nohut_private.not_uploaded(p_restaurant uuid, p_epoch uuid, p_result jsonb) returns boolean
language sql stable set search_path = '' as $$
  select coalesce((p_result->>'revision')::bigint > (select c.last_acked_revision from nohut_private.sync_checkpoints c
    where c.restaurant_id = p_restaurant and c.authority_epoch = p_epoch), false)
$$;
revoke all on function nohut_private.not_uploaded(uuid, uuid, jsonb) from public, anon, authenticated, service_role;

-- Mesai as the person last wrote it, whether or not Nohut POS has it.
create function nohut_private.live_shifts(p_restaurant uuid)
returns table (employee_id uuid, started_at timestamptz, ended_at timestamptz, break_minutes integer)
language sql stable set search_path = '' as $$
  with writes as (
    select distinct on (w.target) w.* from (
      select coalesce(c.envelope->'payload'->>'id', 'mw_' || c.request_id) as target, i.employee_id, c.issued_at,
             c.envelope->'payload' as p,
             case when c.envelope->'payload'->>'date' ~ '^20\d\d-[01]\d-[0-3]\d$' and c.envelope->'payload'->>'start' ~ '^[0-2]\d:[0-5]\d$'
               then ((c.envelope->'payload'->>'date') || ' ' || (c.envelope->'payload'->>'start'))::timestamp end as a,
             case when c.envelope->'payload'->>'end' ~ '^[0-2]\d:[0-5]\d$' then c.envelope->'payload'->>'end' end as e
        from nohut_private.commands c
        join nohut_private.app_users u on u.user_id::text = c.envelope->>'actor_user_id' and u.restaurant_id = c.restaurant_id
        join nohut_private.employee_source_ids i on i.restaurant_id = u.restaurant_id and i.local_id = u.pos_employee_id
       where c.restaurant_id = p_restaurant and c.issued_at > now() - interval '7 days'
         and c.envelope->>'action_type' in ('work_save', 'work_void')
         and (c.state in ('pending', 'processing') and c.expires_at > now()
           or c.state = 'confirmed' and nohut_private.not_uploaded(c.restaurant_id, c.authority_epoch, c.result))) w
     order by w.target, w.issued_at desc
  ), news as (
    select w.* from writes w where not exists (select 1 from nohut_private.shifts s
      where s.restaurant_id = p_restaurant and s.shift_id::text = w.target
        and (s.employee_id <> w.employee_id or s.voided or s.local_updated_at >= w.issued_at))
  )
  select s.employee_id, s.started_at, s.ended_at, coalesce(s.break_minutes, 0)
    from nohut_private.shifts s
   where s.restaurant_id = p_restaurant and not s.voided
     and not exists (select 1 from news n where n.target = s.shift_id::text)
  union all
  select n.employee_id, n.a at time zone 'Europe/Istanbul',
         case when n.e is null then null else (n.a::date + n.e::time
           + case when n.e::time <= n.a::time then interval '1 day' else interval '0' end) at time zone 'Europe/Istanbul' end,
         coalesce((select s.break_minutes from nohut_private.shifts s where s.restaurant_id = p_restaurant and s.shift_id::text = n.target), 0)
    from news n where n.p->>'action' = 'work_save' and n.a is not null
$$;
revoke all on function nohut_private.live_shifts(uuid) from public, anon, authenticated, service_role;

do $$
declare
  patch record;
  def text;
begin
  for patch in select * from (values
    ('nohut_private.owner_team_week(uuid, date)', E'      from nohut_private.shifts s, bounds b\n     where s.restaurant_id = p_rid and not s.voided\n       and s.started_at',
      E'      from nohut_private.live_shifts(p_rid) s, bounds b\n     where s.started_at'),
    ('public.nohut_work_writes(uuid, text, bigint)', 'c.result->>''message'' as message,',
      'c.result->>''message'' as message, nohut_private.not_uploaded(c.restaurant_id, c.authority_epoch, c.result) as waits,'),
    ('public.nohut_work_writes(uuid, text, bigint)', '(m.state = ''confirmed'' and m.issued_at > now() - interval ''10 minutes'')',
      '(m.state = ''confirmed'' and (m.waits or m.issued_at > now() - interval ''10 minutes''))'),
    ('nohut_private.staff_received(uuid, uuid)', '(c.state <> ''confirmed'' or c.issued_at > now() - interval ''10 minutes'')',
      '(c.state <> ''confirmed'' or c.issued_at > now() - interval ''10 minutes'' or nohut_private.not_uploaded(c.restaurant_id, c.authority_epoch, c.result))')
  ) v(fn, a, b) loop
    def := pg_get_functiondef(patch.fn::regprocedure);
    if (length(def) - length(replace(def, patch.a, ''))) / length(patch.a) <> 1 then
      raise exception '%: anchor not found once: %', patch.fn, patch.a;
    end if;
    execute replace(def, patch.a, patch.b);
  end loop;
end $$;

revoke all on function public.nohut_agent_recovery(text, bigint, bigint) from public, anon, authenticated, service_role;
revoke all on function public.nohut_agent_staff_claims(text) from public, anon, authenticated, service_role;
grant execute on function public.nohut_agent_recovery(text, bigint, bigint) to anon;
grant execute on function public.nohut_agent_staff_claims(text) to anon;

commit;
