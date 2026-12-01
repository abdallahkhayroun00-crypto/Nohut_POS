-- REVIEW ONLY. Deploy only after migration/security review.
-- No password or login granted here. Provision a separate login externally.
create role nohut_integration_runtime nologin nosuperuser nobypassrls nocreatedb nocreaterole noreplication;
grant usage on schema nohut_private to nohut_integration_runtime;
-- No direct table access, even to ciphertext or agent token hashes.
-- Privileged helpers are private and enforce the same live owner/device guard.
create function nohut_private.integration_runtime_access(
 p_token text,p_device uuid,p_user uuid,p_session uuid,p_restaurant uuid,p_version bigint,
 p_provider text,p_action text,p_expected bigint default null,p_iv text default null,p_ciphertext text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare answer jsonb; changed integer;
begin
 if p_provider is null or p_provider not in ('trendyol','google-business') or p_action is null or p_action not in ('guard','read','save')
 then raise exception 'invalid_request' using errcode='22023'; end if;
 if not nohut_private.shared_integration_owner_guard(p_token,p_device,p_user,p_session,p_restaurant,p_version)
 then raise exception 'denied' using errcode='42501'; end if;
 if p_action='guard' then return jsonb_build_object('ok',true); end if;
 if p_action='read' then
  if p_provider='trendyol' then
   select jsonb_build_object('revision',t.revision,'iv',t.iv,'ciphertext',t.ciphertext) into answer from nohut_private.trendyol_shared_config t where t.restaurant_id=p_restaurant;
  else
   select jsonb_build_object('revision',t.revision,'iv',t.iv,'ciphertext',t.ciphertext) into answer from nohut_private.google_shared_config t where t.restaurant_id=p_restaurant;
  end if;
  return answer;
 end if;
 -- Owner import is deliberately first-save only. Rotation is a separate workflow.
 if p_expected is distinct from 0 or p_iv is null or p_iv !~ '^[0-9a-f]{24}$'
 or p_ciphertext is null or length(p_ciphertext) not between 34 and 16384 or length(p_ciphertext)%2<>0 or p_ciphertext !~ '^[0-9a-f]+$'
 then raise exception 'invalid_envelope' using errcode='22023'; end if;
 if p_provider='trendyol' then
  insert into nohut_private.trendyol_shared_config(restaurant_id,revision,iv,ciphertext)
  values(p_restaurant,1,p_iv,p_ciphertext) on conflict(restaurant_id) do nothing;
 else
  insert into nohut_private.google_shared_config(restaurant_id,revision,iv,ciphertext)
  values(p_restaurant,1,p_iv,p_ciphertext) on conflict(restaurant_id) do nothing;
 end if;
 get diagnostics changed=row_count;
 return jsonb_build_object('saved',changed=1);
end $$;
revoke all on function nohut_private.integration_runtime_access(text,uuid,uuid,uuid,uuid,bigint,text,text,bigint,text,text) from public,anon,authenticated,service_role;
grant execute on function nohut_private.integration_runtime_access(text,uuid,uuid,uuid,uuid,bigint,text,text,bigint,text,text) to nohut_integration_runtime;
