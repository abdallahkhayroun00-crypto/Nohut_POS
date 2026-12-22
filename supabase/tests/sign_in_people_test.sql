-- Photos before the PIN: only name, username and photo; the right side; nobody inactive.
begin;
do $$
declare
  r1 uuid := gen_random_uuid(); a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); c uuid := gen_random_uuid();
  d uuid := gen_random_uuid(); x uuid := gen_random_uuid(); res jsonb; names text;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner, active) values
    (a, r1, 'syn_sip_owner', 901, 'Yönetici', true, true), (b, r1, 'syn_sip_staff', 902, 'Personel', false, true),
    (c, r1, 'syn_sip_gone', 903, 'Personel', false, false), (d, r1, 'syn_sip_test', null, 'Personel', false, true),
    (x, r1, 'syn_sip_mudur', 904, 'Müdür', false, true);
  insert into nohut_private.staff_profiles(user_id, restaurant_id, phone, photo_url) values (b, r1, '5550000000', 'https://example.invalid/b.jpg');
  res := public.nohut_sign_in_people('personel');
  select string_agg(p->>'username', ',' order by p->>'username') into names from jsonb_array_elements(res->'people') p where p->>'username' like 'syn_sip%';
  if names is distinct from 'syn_sip_staff' then raise exception 'personel: %', names; end if;
  if exists (select 1 from jsonb_array_elements(res->'people') p, jsonb_object_keys(p) k where k not in ('username', 'name', 'photoUrl'))
    or res::text ~ '5550000000' or res::text !~ 'example.invalid/b.jpg' then raise exception 'only what the screen shows'; end if;
  res := public.nohut_sign_in_people('yonetici');
  select string_agg(p->>'username', ',' order by p->>'username') into names from jsonb_array_elements(res->'people') p where p->>'username' like 'syn_sip%';
  if names is distinct from 'syn_sip_mudur,syn_sip_owner' then raise exception 'yonetici: %', names; end if;
  if public.nohut_sign_in_people('baska')->'people' <> '[]' or public.nohut_sign_in_people(null)->'people' <> '[]' then raise exception 'unknown side'; end if;
  if not has_function_privilege('anon', 'public.nohut_sign_in_people(text)', 'execute') then raise exception 'anon'; end if;
end $$;
rollback;
