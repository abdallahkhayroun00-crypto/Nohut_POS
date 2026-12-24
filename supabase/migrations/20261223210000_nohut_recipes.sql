-- Owner 2026-12-23: "how to make" pages (Tarifler) that Personel and Yönetici
-- both read and edit, with the ingredients as a checklist. New tables and
-- functions only. The recipes themselves are typed in the app, not kept here.

create function nohut_private.recipe_items_ok(p jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(p) = 'array' and jsonb_array_length(p) between 1 and 60 then not exists (
    select 1 from jsonb_array_elements(p) x where case when jsonb_typeof(x) = 'object' then
      jsonb_typeof(x->'text') is distinct from 'string' or length(btrim(x->>'text')) not between 1 and 120
      or length(coalesce(x->>'amount', '')) > 60 or length(coalesce(x->>'part', '')) > 40 else true end) else false end
$$;

create table nohut_private.recipes (
  restaurant_id uuid not null references nohut_private.restaurants,
  recipe_id uuid not null,
  name text not null check (length(btrim(name)) between 1 and 80),
  items jsonb not null check (nohut_private.recipe_items_ok(items)),
  note text check (length(note) <= 2000),
  version integer not null default 1,
  deleted boolean not null default false,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  made_at timestamptz,
  made_by uuid,
  primary key (restaurant_id, recipe_id)
);
-- Every earlier text stays, so a wrong edit or delete can be brought back.
create table nohut_private.recipe_history (
  restaurant_id uuid not null,
  recipe_id uuid not null,
  version integer not null,
  body jsonb not null,
  replaced_at timestamptz not null default now(),
  primary key (restaurant_id, recipe_id, version),
  foreign key (restaurant_id, recipe_id) references nohut_private.recipes
);
do $$ declare t text; begin
  foreach t in array array['recipes', 'recipe_history'] loop
    execute format('alter table nohut_private.%I enable row level security', t);
    execute format('alter table nohut_private.%I force row level security', t);
    execute format('create policy %I on nohut_private.%I for all to %I using (true) with check (true)', t || '_owner', t, current_user);
    execute format('revoke all on nohut_private.%I from public, anon, authenticated, service_role', t);
  end loop;
end $$;

create function nohut_private.recipe_json(r nohut_private.recipes) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', r.recipe_id, 'name', r.name, 'items', r.items, 'note', r.note, 'version', r.version, 'deleted', r.deleted,
    'updatedAt', r.updated_at, 'updatedBy', nohut_private.staff_profile_json(r.updated_by)->>'name',
    'madeAt', r.made_at, 'madeBy', nohut_private.staff_profile_json(r.made_by)->>'name')
$$;

-- Whoever works in the shop (Personel) or manages it (Yönetici).
create function nohut_private.recipe_restaurant(p_device_id uuid, p_client text, p_permission_version bigint) returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  sid uuid := nullif(public.nohut_jwt_claim('session_id'), '')::uuid;
begin
  if nohut_private.authorize(uid, sid, p_device_id, p_client, 'shifts.self', p_permission_version) is distinct from 'ok'
    and nohut_private.authorize(uid, sid, p_device_id, p_client, 'staff.manage', p_permission_version) is distinct from 'ok' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return (select restaurant_id from nohut_private.app_users where user_id = uid);
end $$;

create function public.nohut_recipes_view(p_device_id uuid, p_client text, p_permission_version bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare rid uuid := nohut_private.recipe_restaurant(p_device_id, p_client, p_permission_version);
begin
  return jsonb_build_object('status', 'ok', 'recipes', (select coalesce(jsonb_agg(nohut_private.recipe_json(r) order by lower(r.name), r.recipe_id), '[]'::jsonb)
    from nohut_private.recipes r where r.restaurant_id = rid and not r.deleted));
end $$;

-- p_version is the version on the screen (0 = new). Somebody else changed it
-- meanwhile: nothing is written and the newer recipe comes back.
create function public.nohut_recipe_save(p_device_id uuid, p_client text, p_permission_version bigint,
  p_id uuid, p_version integer, p_name text, p_items jsonb, p_note text default null, p_deleted boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  rid uuid := nohut_private.recipe_restaurant(p_device_id, p_client, p_permission_version);
  uid uuid := auth.uid();
  r nohut_private.recipes;
  nm text := btrim(coalesce(p_name, ''));
  nt text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if p_id is null or p_version is null or p_deleted is null or length(nm) not between 1 and 80 or length(coalesce(nt, '')) > 2000
    or nohut_private.recipe_items_ok(p_items) is not true then
    return jsonb_build_object('status', 'invalid');
  end if;
  if p_version = 0 then
    if (select count(*) from nohut_private.recipes where restaurant_id = rid and not deleted) >= 200 then return jsonb_build_object('status', 'full'); end if;
    insert into nohut_private.recipes(restaurant_id, recipe_id, name, items, note, updated_by) values (rid, p_id, nm, p_items, nt, uid)
      on conflict do nothing;
  end if;
  select * into r from nohut_private.recipes where restaurant_id = rid and recipe_id = p_id for update;
  if not found then return jsonb_build_object('status', 'not_found'); end if;
  -- Already so: a new recipe, or the same save sent twice.
  if r.name = nm and r.items = p_items and r.note is not distinct from nt and r.deleted = p_deleted then
    return jsonb_build_object('status', 'ok', 'recipe', nohut_private.recipe_json(r));
  end if;
  if r.version <> p_version then return jsonb_build_object('status', 'changed', 'recipe', nohut_private.recipe_json(r)); end if;
  insert into nohut_private.recipe_history(restaurant_id, recipe_id, version, body) values (rid, p_id, r.version, nohut_private.recipe_json(r));
  update nohut_private.recipes set name = nm, items = p_items, note = nt, deleted = p_deleted, version = r.version + 1, updated_at = now(), updated_by = uid
   where restaurant_id = rid and recipe_id = p_id returning * into r;
  return jsonb_build_object('status', 'ok', 'recipe', nohut_private.recipe_json(r));
end $$;

-- "Hazırlandı": the checklist was finished; shows who made it last.
create function public.nohut_recipe_made(p_device_id uuid, p_client text, p_permission_version bigint, p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  rid uuid := nohut_private.recipe_restaurant(p_device_id, p_client, p_permission_version);
  r nohut_private.recipes;
begin
  update nohut_private.recipes set made_at = now(), made_by = auth.uid()
   where restaurant_id = rid and recipe_id = p_id and not deleted returning * into r;
  if not found then return jsonb_build_object('status', 'not_found'); end if;
  return jsonb_build_object('status', 'ok', 'recipe', nohut_private.recipe_json(r));
end $$;

revoke all on function nohut_private.recipe_items_ok(jsonb), nohut_private.recipe_json(nohut_private.recipes),
  nohut_private.recipe_restaurant(uuid, text, bigint), public.nohut_recipes_view(uuid, text, bigint),
  public.nohut_recipe_save(uuid, text, bigint, uuid, integer, text, jsonb, text, boolean),
  public.nohut_recipe_made(uuid, text, bigint, uuid) from public, anon, authenticated, service_role;
grant execute on function public.nohut_recipes_view(uuid, text, bigint),
  public.nohut_recipe_save(uuid, text, bigint, uuid, integer, text, jsonb, text, boolean),
  public.nohut_recipe_made(uuid, text, bigint, uuid) to authenticated;
