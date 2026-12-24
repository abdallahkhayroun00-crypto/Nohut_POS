-- Synthetic tests: Tarifler, read and edited by Personel and Yönetici.
begin;
do $$
declare
  r1 uuid := 'f7000000-0000-4000-8000-000000000001'; r2 uuid := 'f7000000-0000-4000-8000-000000000002';
  boss uuid := 'f7000000-0000-4000-8000-000000000101'; staff uuid := 'f7000000-0000-4000-8000-000000000102'; nobody uuid := 'f7000000-0000-4000-8000-000000000103'; far uuid := 'f7000000-0000-4000-8000-000000000104';
  d1 uuid := 'f7000000-0000-4000-8000-000000000201'; d2 uuid := 'f7000000-0000-4000-8000-000000000202'; d3 uuid := 'f7000000-0000-4000-8000-000000000203'; d4 uuid := 'f7000000-0000-4000-8000-000000000204';
  s1 uuid := 'f7000000-0000-4000-8000-000000000301'; s2 uuid := 'f7000000-0000-4000-8000-000000000302'; s3 uuid := 'f7000000-0000-4000-8000-000000000303'; s4 uuid := 'f7000000-0000-4000-8000-000000000304';
  a uuid := 'f7000000-0000-4000-8000-000000000401';
  items jsonb := '[{"text":"Un","amount":"2 bardak"},{"text":"Su","part":"Üst"}]';
  more jsonb := '[{"text":"Un","amount":"3 bardak"}]';
  res jsonb;
  caught boolean;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1), (r2);
  insert into nohut_private.app_users(user_id, restaurant_id, username, role_template, is_owner) values
    (boss, r1, 'syn_rboss', 'Yönetici', false), (staff, r1, 'syn_rstaff', 'Personel', false),
    (nobody, r1, 'syn_rnobody', 'Personel', false), (far, r2, 'syn_rfar', 'Personel', false);
  perform nohut_private.enroll_device(boss, d1, s1, 'yonetici', 'Phone');
  perform nohut_private.enroll_device(staff, d2, s2, 'personel', 'Phone');
  perform nohut_private.enroll_device(nobody, d3, s3, 'personel', 'Phone');
  perform nohut_private.enroll_device(far, d4, s4, 'personel', 'Phone');
  insert into nohut_private.user_grants(user_id, operation_id, granted_by) values
    (boss, 'staff.manage', boss), (staff, 'shifts.self', boss), (far, 'shifts.self', far);

  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
  set local role authenticated;
  -- Personel writes one; sent twice it stays one.
  res := public.nohut_recipe_save(d2, 'personel', 1, a, 0, ' Hamur ', items, 'Karıştır');
  assert res->>'status' = 'ok' and res->'recipe'->>'version' = '1' and res->'recipe'->>'name' = 'Hamur' and res->'recipe'->>'updatedBy' = 'syn_rstaff', res::text;
  assert public.nohut_recipe_save(d2, 'personel', 1, a, 0, 'Hamur', items, 'Karıştır')->'recipe'->>'version' = '1', 'twice is once';
  assert public.nohut_recipe_save(d2, 'personel', 1, gen_random_uuid(), 0, 'Boş', '[]')->>'status' = 'invalid', 'no ingredient';
  assert public.nohut_recipe_save(d2, 'personel', 1, gen_random_uuid(), 0, '  ', items)->>'status' = 'invalid', 'no name';
  assert public.nohut_recipe_save(d2, 'personel', 1, gen_random_uuid(), 0, 'x', '[{"text":" "}]')->>'status' = 'invalid', 'empty row';
  assert public.nohut_recipe_save(d2, 'personel', 1, gen_random_uuid(), 0, 'x', '["Un"]')->>'status' = 'invalid', 'not an object';
  assert public.nohut_recipe_save(d2, 'personel', 1, gen_random_uuid(), 0, 'x', null)->>'status' = 'invalid', 'nothing';
  assert public.nohut_recipe_save(d2, 'personel', 1, gen_random_uuid(), 4, 'x', items)->>'status' = 'not_found', 'an unknown one';

  -- Yönetici reads and edits the same one.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'session_id', s1, 'aal', 'aal1')::text, true);
  assert public.nohut_recipes_view(d1, 'yonetici', 1)->'recipes'->0->'items'->1->>'part' = 'Üst', 'read';
  res := public.nohut_recipe_save(d1, 'yonetici', 1, a, 1, 'Hamur', more, 'Karıştır');
  assert res->>'status' = 'ok' and res->'recipe'->>'version' = '2', res::text;

  -- An old screen does not overwrite it.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', staff, 'session_id', s2, 'aal', 'aal1')::text, true);
  res := public.nohut_recipe_save(d2, 'personel', 1, a, 1, 'Eski', items);
  assert res->>'status' = 'changed' and res->'recipe'->'items' = more, res::text;
  res := public.nohut_recipe_made(d2, 'personel', 1, a);
  assert res->'recipe'->>'madeBy' = 'syn_rstaff' and res->'recipe'->>'madeAt' is not null and res->'recipe'->>'version' = '2', res::text;
  assert public.nohut_recipe_save(d2, 'personel', 1, a, 2, 'Hamur', more, 'Karıştır', true)->>'status' = 'ok', 'delete';
  assert public.nohut_recipes_view(d2, 'personel', 1)->'recipes' = '[]'::jsonb, 'gone from the list';
  assert public.nohut_recipe_made(d2, 'personel', 1, a)->>'status' = 'not_found', 'a deleted one is not made';
  assert public.nohut_recipe_save(d2, 'personel', 1, a, 3, 'Hamur', more, 'Karıştır')->>'status' = 'ok', 'brought back';

  -- Another restaurant, a person without rights, and nobody signed in.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', far, 'session_id', s4, 'aal', 'aal1')::text, true);
  assert public.nohut_recipes_view(d4, 'personel', 1)->'recipes' = '[]'::jsonb, 'other restaurant';
  assert public.nohut_recipe_made(d4, 'personel', 1, a)->>'status' = 'not_found', 'other restaurant made';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', nobody, 'session_id', s3, 'aal', 'aal1')::text, true);
  caught := false;
  begin perform public.nohut_recipes_view(d3, 'personel', 1); exception when insufficient_privilege then caught := true; end;
  assert caught, 'no right';
  reset role;
  assert (select count(*) from nohut_private.recipe_history where recipe_id = a) = 3, 'old texts stay';
  assert not has_function_privilege('anon', 'public.nohut_recipes_view(uuid,text,bigint)', 'execute');
  assert not has_table_privilege('authenticated', 'nohut_private.recipes', 'select');
end $$;
rollback;
