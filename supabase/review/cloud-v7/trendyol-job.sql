-- REVIEW ONLY: private provider queue, no external network, no production DDL.
-- Worker receives one durable dispatch permit. A lost permit is NOT retried.
create table nohut_v7_review.trendyol_gate(
 tenant_id uuid primary key references nohut_v7_review.tenant,
 generation bigint not null check(generation>0),
 enabled boolean not null default false,
 supplier_id text not null check(length(supplier_id) between 1 and 40),
 store_id text not null check(length(store_id) between 1 and 40)
);
create table nohut_v7_review.trendyol_job(
 tenant_id uuid not null references nohut_v7_review.tenant,
 request_id uuid not null,
 generation bigint not null,
 actor_id uuid not null references nohut_private.app_users,
 session_id uuid not null,
 device_id uuid not null,
 permission_version bigint not null,
 supplier_id text not null, store_id text not null,
 package_id text not null check(length(package_id) between 1 and 200),
 action text not null check(action in ('accept','ready')),
 prep_minutes integer,
 state text not null default 'queued' check(state in ('queued','dispatched','confirmed','unknown','denied','expired','no_change')),
 expires_at timestamptz not null,
 dispatch_id uuid unique,
 created_at timestamptz not null default clock_timestamp(),
 observed_status text,
 primary key(tenant_id,request_id),
 unique(tenant_id,supplier_id,store_id,package_id,action),
 check((action='accept' and prep_minutes between 5 and 120 and prep_minutes is not null) or (action='ready' and prep_minutes is null))
);
revoke all on nohut_v7_review.trendyol_gate,nohut_v7_review.trendyol_job from public,anon,authenticated,service_role;
create function nohut_v7_review.trendyol_guard(t uuid,g bigint)
returns nohut_v7_review.trendyol_gate language plpgsql security invoker set search_path='' as $$
declare gate nohut_v7_review.trendyol_gate%rowtype;
begin
 perform 1 from nohut_v7_review.tenant x where x.id=t for update;
 select * into gate from nohut_v7_review.trendyol_gate x where x.tenant_id=t for update;
 if not found or not gate.enabled or gate.generation is distinct from g then raise exception 'provider_disabled' using errcode='42501'; end if;
 perform 1 from nohut_private.restaurants x where x.restaurant_id=t for update;
 perform 1 from nohut_private.authority_epochs x where x.restaurant_id=t for update;
 if exists(select 1 from nohut_private.authority_epochs x where x.restaurant_id=t and x.retired_at is null)
 then raise exception 'legacy_authority_active' using errcode='42501'; end if;
 return gate;
end $$;
create function nohut_v7_review.trendyol_enqueue(p_device uuid,p_version bigint,p_generation bigint,p_request uuid,p_package text,p_action text,p_prep integer)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare ctx record; gate nohut_v7_review.trendyol_gate%rowtype; old nohut_v7_review.trendyol_job%rowtype; sid uuid;
begin
 if p_request is null or p_package is null or length(p_package) not between 1 and 200 or p_action is null
 or p_action not in ('accept','ready') or (p_action='accept' and (p_prep is null or p_prep not between 5 and 120))
 or (p_action='ready' and p_prep is not null) then raise exception 'invalid_command' using errcode='22023'; end if;
 select * into strict ctx from nohut_v7_review.session_context(p_device,p_version,p_generation,'online.act');
 gate:=nohut_v7_review.trendyol_guard(ctx.tenant_id,p_generation);
 sid:=nullif(public.nohut_jwt_claim('session_id'),'')::uuid;
 select * into old from nohut_v7_review.trendyol_job j where j.tenant_id=ctx.tenant_id and j.request_id=p_request;
 if found then
  if old.actor_id<>ctx.actor_id or old.generation<>p_generation or old.package_id<>p_package or old.action<>p_action or old.prep_minutes is distinct from p_prep
  then raise exception 'request_conflict' using errcode='23505'; end if;
  return jsonb_build_object('request_id',p_request,'state',old.state);
 end if;
 if not exists(select 1 from nohut_private.platform_order_records r where r.restaurant_id=ctx.tenant_id and r.platform='trendyol'
   and r.external_supplier_id=gate.supplier_id and r.external_store_id=gate.store_id and r.external_order_id=p_package and r.deleted_at is null)
 then raise exception 'unknown_package' using errcode='22023'; end if;
 insert into nohut_v7_review.trendyol_job(tenant_id,request_id,generation,actor_id,session_id,device_id,permission_version,supplier_id,store_id,package_id,action,prep_minutes,expires_at)
 values(ctx.tenant_id,p_request,p_generation,ctx.actor_id,sid,p_device,p_version,gate.supplier_id,gate.store_id,p_package,p_action,p_prep,clock_timestamp()+interval '5 minutes');
 return jsonb_build_object('request_id',p_request,'state','queued');
end $$;
-- Called by a future exclusive server worker AFTER authenticated provider GET.
-- The caller must commit before PUT. Only the first successful call returns a permit.
create function nohut_v7_review.trendyol_reserve(t uuid,g bigint,r uuid,p_observed text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare gate nohut_v7_review.trendyol_gate%rowtype; j nohut_v7_review.trendyol_job%rowtype; d nohut_private.devices%rowtype; permit uuid;
begin
 gate:=nohut_v7_review.trendyol_guard(t,g);
 select * into j from nohut_v7_review.trendyol_job x where x.tenant_id=t and x.request_id=r for update;
 if not found or j.generation<>g or j.supplier_id<>gate.supplier_id or j.store_id<>gate.store_id then raise exception 'unknown_job' using errcode='22023'; end if;
 if j.state<>'queued' then return jsonb_build_object('state',j.state,'dispatch',false); end if;
 if j.expires_at<=clock_timestamp() then update nohut_v7_review.trendyol_job x set state='expired' where x.tenant_id=t and x.request_id=r; return jsonb_build_object('state','expired','dispatch',false); end if;
 select * into d from nohut_private.devices x where x.device_id=j.device_id and x.user_id=j.actor_id and x.revoked_at is null for share;
 if not found or nohut_private.authorize(j.actor_id,j.session_id,j.device_id,d.client,'online.act',j.permission_version) is distinct from 'ok'
 or not exists(select 1 from auth.sessions s where s.id=j.session_id and s.user_id=j.actor_id and (s.not_after is null or s.not_after>clock_timestamp()))
 or not exists(select 1 from nohut_v7_review.trusted_unlock u where u.session_id=j.session_id and u.user_id=j.actor_id and u.device_id=j.device_id and u.permission_version=j.permission_version and u.revoked_at is null and u.expires_at>clock_timestamp())
 then update nohut_v7_review.trendyol_job x set state='denied' where x.tenant_id=t and x.request_id=r; return jsonb_build_object('state','denied','dispatch',false); end if;
 if (j.action='accept' and p_observed in ('Picking','Invoiced')) or (j.action='ready' and p_observed='Invoiced') then
  update nohut_v7_review.trendyol_job x set state='no_change',observed_status=p_observed where x.tenant_id=t and x.request_id=r;
  return jsonb_build_object('state','no_change','dispatch',false);
 end if;
 if p_observed is distinct from (case j.action when 'accept' then 'Created' else 'Picking' end) then
  return jsonb_build_object('state','queued','dispatch',false);
 end if;
 permit:=gen_random_uuid();
 update nohut_v7_review.trendyol_job x set state='dispatched',dispatch_id=permit,observed_status=p_observed where x.tenant_id=t and x.request_id=r;
 return jsonb_build_object('state','dispatched','dispatch',true,'dispatch_id',permit,'package_id',j.package_id,'action',j.action,'preparation_minutes',j.prep_minutes);
end $$;
-- Readback only; no reset to queued and no repeat PUT after an ambiguous result.
create function nohut_v7_review.trendyol_observe(t uuid,g bigint,r uuid,p_dispatch uuid,p_observed text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare gate nohut_v7_review.trendyol_gate%rowtype; j nohut_v7_review.trendyol_job%rowtype; next_state text;
begin
 gate:=nohut_v7_review.trendyol_guard(t,g);
 select * into j from nohut_v7_review.trendyol_job x where x.tenant_id=t and x.request_id=r for update;
 if not found or j.generation<>g or j.dispatch_id is null or j.dispatch_id is distinct from p_dispatch
 or j.supplier_id<>gate.supplier_id or j.store_id<>gate.store_id then raise exception 'invalid_dispatch' using errcode='42501'; end if;
 if j.state='confirmed' then return jsonb_build_object('state','confirmed','dispatch',false); end if;
 if j.state not in ('dispatched','unknown') then raise exception 'invalid_state' using errcode='22023'; end if;
 next_state:=case when (j.action='accept' and p_observed in ('Picking','Invoiced')) or (j.action='ready' and p_observed='Invoiced') then 'confirmed' else 'unknown' end;
 update nohut_v7_review.trendyol_job x set state=next_state,observed_status=case when p_observed in ('Created','Picking','Invoiced','Cancelled','Delivered') then p_observed else null end where x.tenant_id=t and x.request_id=r;
 return jsonb_build_object('state',next_state,'dispatch',false);
end $$;
revoke all on function nohut_v7_review.trendyol_guard(uuid,bigint),
 nohut_v7_review.trendyol_enqueue(uuid,bigint,bigint,uuid,text,text,integer),
 nohut_v7_review.trendyol_reserve(uuid,bigint,uuid,text),
 nohut_v7_review.trendyol_observe(uuid,bigint,uuid,uuid,text) from public,anon,authenticated,service_role;
