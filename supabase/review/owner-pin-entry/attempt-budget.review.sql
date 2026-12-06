-- REVIEW ONLY, #111. Durable account-wide attempt budget for the future
-- owner username/PIN enrollment broker. No credentials, sessions, or MFA
-- changes. The broker MUST reserve BEFORE testing a candidate PIN.
-- Keep this outside migrations until independent review and CLI packaging.
create table nohut_private.owner_pin_entry_budget (
  user_id uuid primary key references nohut_private.app_users(user_id),
  short_start timestamptz not null,
  short_count integer not null check (short_count between 0 and 5),
  day_start timestamptz not null,
  day_count integer not null check (day_count between 0 and 10)
);
alter table nohut_private.owner_pin_entry_budget enable row level security;
alter table nohut_private.owner_pin_entry_budget force row level security;
do $$
begin
  execute format('create policy owner_pin_entry_budget_owner on nohut_private.owner_pin_entry_budget for all to %I using (true) with check (true)', current_user);
end $$;
revoke all on nohut_private.owner_pin_entry_budget from public, anon, authenticated, service_role;

-- Only the trusted enrollment broker can call this RPC. User UUID is resolved
-- from the configured owner mapping, never accepted from the browser.
-- Every reserved attempt (including an abandoned request) costs one slot.
-- No reset-on-success endpoint. The account budget is shared by all IPs,
-- devices and broker instances. The reservation must commit before auth.
create function public.nohut_reserve_owner_pin_entry(p_owner_id uuid)
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare
  ts timestamptz := clock_timestamp();
  allowed boolean;
begin
  if not exists (
    select 1 from nohut_private.app_users
    where user_id = p_owner_id and active and is_owner
  ) then return false; end if;

  insert into nohut_private.owner_pin_entry_budget
    (user_id, short_start, short_count, day_start, day_count)
    values (p_owner_id, ts, 0, ts, 0)
    on conflict (user_id) do nothing;

  -- Serialize competing attempts on the same account. Refresh the clock
  -- after locking, so a blocked concurrent request cannot move time backward.
  perform 1 from nohut_private.owner_pin_entry_budget
    where user_id = p_owner_id for update;
  ts := clock_timestamp();
  update nohut_private.owner_pin_entry_budget
    set short_count = case when ts >= short_start + interval '15 minutes' then 0 else short_count end,
        short_start = case when ts >= short_start + interval '15 minutes' then ts else short_start end,
        day_count = case when ts >= day_start + interval '24 hours' then 0 else day_count end,
        day_start = case when ts >= day_start + interval '24 hours' then ts else day_start end
    where user_id = p_owner_id;
  update nohut_private.owner_pin_entry_budget
    set short_count = short_count + 1, day_count = day_count + 1
    where user_id = p_owner_id and short_count < 5 and day_count < 10
    returning true into allowed;
  return coalesce(allowed, false);
end $$;
revoke all on function public.nohut_reserve_owner_pin_entry(uuid) from public, anon, authenticated;
grant execute on function public.nohut_reserve_owner_pin_entry(uuid) to service_role;
