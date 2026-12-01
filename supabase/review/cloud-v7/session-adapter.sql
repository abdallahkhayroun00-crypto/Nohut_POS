-- REVIEW ONLY. Apply after current migrations and table-cash-executor.sql
-- in a disposable database. No new public RPC, no runtime grants.
-- The real auth control plane supplies identity and permissions, while
-- the experimental transaction tables remain isolated from V6 projections.
create table nohut_v7_review.cutover_gate (
  tenant_id uuid primary key references nohut_v7_review.tenant,
  enabled boolean not null default false,
  generation bigint not null check(generation>0)
);
create table nohut_v7_review.trusted_unlock (
  session_id uuid primary key references nohut_private.sessions,
  user_id uuid not null references nohut_private.app_users,
  device_id uuid not null references nohut_private.devices,
  permission_version bigint not null,
  expires_at timestamptz not null,
  revoked_at timestamptz
);
-- Only a future trusted server enrollment/unlock issuer can write proofs.
-- No issuance function is supplied; tests insert synthetic proofs as owner.
revoke all on nohut_v7_review.cutover_gate,nohut_v7_review.trusted_unlock from public,anon,authenticated,service_role;

create function nohut_v7_review.session_context(
  p_device uuid,p_permission_version bigint,p_generation bigint,p_permission text)
returns table(tenant_id uuid,actor_id uuid,grants text[])
language plpgsql security invoker set search_path='' as $$
declare
  uid uuid:=auth.uid();
  sid uuid:=nullif(public.nohut_jwt_claim('session_id'),'')::uuid;
  u nohut_private.app_users%rowtype;
  d nohut_private.devices%rowtype;
  g nohut_v7_review.cutover_gate%rowtype;
  rid uuid;
begin
  if uid is null or sid is null or p_device is null or
     public.nohut_jwt_claim('role') is distinct from 'authenticated' or
     p_permission not in ('orders.create','orders.edit','orders.move','orders.release','payments.take','tables.view','menu.view','online.act')
  then raise exception 'forbidden' using errcode='42501'; end if;
  select x.restaurant_id into rid from nohut_private.app_users x where x.user_id=uid and x.active;
  if not found then raise exception 'forbidden' using errcode='42501'; end if;
  -- Same tenant lock order as the executor. No old Windows authority change.
  perform 1 from nohut_v7_review.tenant x where x.id=rid for update;
  if not found then raise exception 'cloud_mode_disabled' using errcode='42501'; end if;
  select * into g from nohut_v7_review.cutover_gate x where x.tenant_id=rid for share;
  if not found or not g.enabled or g.generation is distinct from p_generation then
    raise exception 'cloud_mode_disabled' using errcode='42501';
  end if;
  select * into u from nohut_private.app_users x where x.user_id=uid and x.restaurant_id=rid and x.active for share;
  if not found then raise exception 'forbidden' using errcode='42501'; end if;
  if u.is_owner and public.nohut_jwt_claim('aal') is distinct from 'aal2' then
    raise exception 'mfa_required' using errcode='42501';
  end if;
  select * into d from nohut_private.devices x where x.device_id=p_device and x.user_id=uid and x.revoked_at is null for share;
  if not found or d.pin_verifier is null then raise exception 'device_not_trusted' using errcode='42501'; end if;
  perform 1 from nohut_private.sessions x where x.session_id=sid and x.user_id=uid and x.device_id=p_device and x.revoked_at is null for share;
  if not found then raise exception 'session_revoked' using errcode='42501'; end if;
  perform 1 from auth.sessions x where x.id=sid and x.user_id=uid
    and (x.not_after is null or x.not_after>clock_timestamp()) for share;
  if not found then raise exception 'provider_session_revoked' using errcode='42501'; end if;
  perform 1 from nohut_v7_review.trusted_unlock x where x.session_id=sid and x.user_id=uid
    and x.device_id=p_device and x.permission_version=u.permission_version
    and x.revoked_at is null and x.expires_at>clock_timestamp() for share;
  if not found then raise exception 'trusted_unlock_required' using errcode='42501'; end if;
  -- Client is derived from the registered device, never supplied by caller.
  if nohut_private.authorize(uid,sid,p_device,d.client,p_permission,p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode='42501';
  end if;
  return query select rid,uid,nohut_private.effective_grants(uid);
end $$;

create function nohut_v7_review.execute_session(
  p_device uuid,p_permission_version bigint,p_generation bigint,p_request uuid,p_operation text,p_payload jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare ctx record; permission text;
begin
  permission:=case p_operation when 'open_table' then 'orders.create' when 'add_line' then 'orders.edit'
    when 'move_table' then 'orders.move' when 'cash_payment' then 'payments.take'
    when 'close_table' then 'orders.release' else null end;
  if permission is null then raise exception 'unsupported_operation' using errcode='22023'; end if;
  select * into strict ctx from nohut_v7_review.session_context(p_device,p_permission_version,p_generation,permission);
  -- The reference executor's actor snapshot is refreshed only from verified
  -- control-plane grants, never a grant, tenant or actor ID from a client.
  insert into nohut_v7_review.actor(tenant_id,id,active,grants)
    values(ctx.tenant_id,ctx.actor_id,true,ctx.grants)
    on conflict(tenant_id,id) do update set active=true,grants=excluded.grants;
  return nohut_v7_review.execute_command(ctx.tenant_id,ctx.actor_id,p_request,p_operation,p_payload);
end $$;

create function nohut_v7_review.read_tables_session(p_device uuid,p_permission_version bigint,p_generation bigint)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare ctx record;
begin
  select * into strict ctx from nohut_v7_review.session_context(p_device,p_permission_version,p_generation,'tables.view');
  return jsonb_build_object('status','ok','generation',p_generation,'orders',
    (select coalesce(jsonb_agg(jsonb_build_object('order_id',o.id,'table_no',o.table_no,'version',o.version,
       'total_kurus',o.total,'paid_kurus',o.paid,'due_kurus',o.total-o.paid,'daily_number',o.daily_number)
       order by o.table_no),'[]'::jsonb)
     from nohut_v7_review.orders o where o.tenant_id=ctx.tenant_id and not o.closed));
end $$;

revoke all on function nohut_v7_review.session_context(uuid,bigint,bigint,text),
  nohut_v7_review.execute_session(uuid,bigint,bigint,uuid,text,jsonb),
  nohut_v7_review.read_tables_session(uuid,bigint,bigint) from public,anon,authenticated,service_role;
