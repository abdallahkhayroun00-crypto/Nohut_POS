-- The Nohut POS link had a fixed 30-day life and nothing extended it, so the
-- phones would have stopped syncing on 30 December. Owner 2026-12-22: renew it
-- by itself. Every accepted call of a live link moves the end to 30 days from
-- now, written at most once a day. A revoked or already expired link, or one of
-- a retired authority, is refused before this point and is never revived.
begin;

create or replace function nohut_private.authenticate_windows_agent(p_token text)
returns nohut_private.windows_agents language plpgsql security invoker set search_path=pg_catalog,nohut_private
as $$
declare a nohut_private.windows_agents%rowtype; h bytea;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' then
    raise exception 'agent authentication failed' using errcode='42501';
  end if;
  h:=sha256(convert_to(p_token,'UTF8'));
  select * into a from nohut_private.windows_agents x where x.token_sha256=h;
  if not found then raise exception 'agent authentication failed' using errcode='42501'; end if;
  perform 1 from nohut_private.authority_epochs e where e.restaurant_id=a.restaurant_id
    and e.authority_epoch=a.authority_epoch and e.retired_at is null for update;
  if not found then raise exception 'agent authentication failed' using errcode='42501'; end if;
  select * into a from nohut_private.windows_agents x where x.token_sha256=h
    and x.revoked_at is null and x.expires_at>clock_timestamp() for share;
  if not found then raise exception 'agent authentication failed' using errcode='42501'; end if;
  if a.expires_at < clock_timestamp()+interval '29 days' then
    update nohut_private.windows_agents x set expires_at=clock_timestamp()+interval '30 days'
      where x.agent_id=a.agent_id returning * into a;
  end if;
  return a;
end $$;

commit;
