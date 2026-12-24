-- Reviews of Yemeksepeti and Migros Yemek (owner 2026-12-23): neither offers
-- them to us through an API, but the restaurant's own Android phone receives
-- the notifications of the partner app. Nohut on that phone hands over the
-- text; everybody allowed gets our notification, the POS keeps the row.
-- Adds one table and three functions; nothing existing is changed.
begin;

create table nohut_private.heard_reviews (
  restaurant_id uuid not null references nohut_private.restaurants(restaurant_id) on delete cascade,
  platform text not null check (platform in ('yemeksepeti', 'migros_yemek')),
  review_key text not null check (review_key ~ '^[0-9a-f]{16,64}$'),
  comment text not null check (length(comment) between 1 and 2000),
  -- Tenths of a star like every other review; null when the text names none.
  average integer check (average between 0 and 50),
  heard_at timestamptz not null,
  created_at timestamptz not null default now(),
  device_id uuid not null,
  primary key (restaurant_id, platform, review_key)
);
create index heard_reviews_recent_idx on nohut_private.heard_reviews (restaurant_id, heard_at desc);
alter table nohut_private.heard_reviews enable row level security;
alter table nohut_private.heard_reviews force row level security;
do $$ begin
  execute format('create policy heard_reviews_owner on nohut_private.heard_reviews for all to %I using (true) with check (true)', current_user);
end $$;
revoke all on nohut_private.heard_reviews from public, anon, authenticated, service_role;

create function nohut_private.heard_reviews_json(p_restaurant uuid) returns jsonb
language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('platform', h.platform, 'reviewId', h.review_key, 'comment', h.comment,
      'average', h.average, 'createdAt', to_char(h.heard_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'))
      order by h.heard_at desc), '[]'::jsonb)
    from (select * from nohut_private.heard_reviews r where r.restaurant_id = p_restaurant
           order by r.heard_at desc limit 200) h
$$;
revoke all on function nohut_private.heard_reviews_json(uuid) from public, anon, authenticated, service_role;

create function public.nohut_review_heard(p_device_id uuid, p_client text, p_permission_version bigint,
  p_platform text, p_key text, p_comment text, p_average integer, p_heard_at timestamptz)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  rid uuid;
  words text := btrim(coalesce(p_comment, ''));
begin
  if uid is null or nohut_private.authorize(uid, nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
      p_device_id, p_client, 'reviews.view', p_permission_version) is distinct from 'ok' then
    return jsonb_build_object('status', 'forbidden');
  end if;
  if p_platform is null or p_platform not in ('yemeksepeti', 'migros_yemek') or coalesce(p_key, '') !~ '^[0-9a-f]{16,64}$'
    or length(words) not between 1 and 2000 or p_heard_at is null
    or (p_average is not null and p_average not between 0 and 50) then
    return jsonb_build_object('status', 'invalid');
  end if;
  -- A phone that was off for long, or whose clock is wrong.
  if p_heard_at < now() - interval '30 days' or p_heard_at > now() + interval '10 minutes' then
    return jsonb_build_object('status', 'invalid');
  end if;
  select u.restaurant_id into rid from nohut_private.app_users u where u.user_id = uid;
  perform pg_advisory_xact_lock(hashtextextended('heard:' || rid, 0));
  if (select count(*) from nohut_private.heard_reviews h where h.restaurant_id = rid and h.created_at > now() - interval '1 day') >= 200 then
    return jsonb_build_object('status', 'too_many');
  end if;
  -- Two phones with the partner app hear the same review once each.
  if exists (select 1 from nohut_private.heard_reviews h where h.restaurant_id = rid and h.platform = p_platform
      and h.comment = words and h.device_id <> p_device_id
      and h.heard_at between p_heard_at - interval '10 minutes' and p_heard_at + interval '10 minutes') then
    return jsonb_build_object('status', 'ok', 'known', true);
  end if;
  insert into nohut_private.heard_reviews(restaurant_id, platform, review_key, comment, average, heard_at, device_id)
  values (rid, p_platform, p_key, words, p_average, p_heard_at, p_device_id) on conflict do nothing;
  if not found then return jsonb_build_object('status', 'ok', 'known', true); end if;
  -- The id Nohut POS gives the same row (review:<reviewKey>): one alert.
  if p_heard_at > now() - interval '24 hours' then
    perform nohut_private.notify_app(rid, 'review:' || p_platform || ':phone:phone:' || p_key, 'review',
      case when p_average <= 25 then 'urgent' else 'warning' end, 'reviews.view',
      array['windows', 'personel', 'yonetici'], null,
      'Yeni Yorum · ' || case p_platform when 'yemeksepeti' then 'Yemeksepeti' else 'Migros Yemek' end,
      coalesce(to_char(p_average / 10.0, 'FM0.0') || ' ★ ', '') || left(words, 300), now());
  end if;
  return jsonb_build_object('status', 'ok');
end $$;

create function public.nohut_heard_reviews_view(p_device_id uuid, p_client text, p_permission_version bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null or nohut_private.authorize(uid, nullif(public.nohut_jwt_claim('session_id'), '')::uuid,
      p_device_id, p_client, 'reviews.view', p_permission_version) is distinct from 'ok' then
    return jsonb_build_object('status', 'forbidden');
  end if;
  return jsonb_build_object('status', 'ok', 'reviews', nohut_private.heard_reviews_json(
    (select u.restaurant_id from nohut_private.app_users u where u.user_id = uid)));
end $$;

-- Volatile: signing in the agent takes a row lock (see 20261223150000).
create function public.nohut_agent_heard_reviews(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a nohut_private.windows_agents;
begin
  a := nohut_private.authenticate_windows_agent(p_token);
  return jsonb_build_object('status', 'ok', 'reviews', nohut_private.heard_reviews_json(a.restaurant_id));
end $$;

revoke all on function public.nohut_review_heard(uuid, text, bigint, text, text, text, integer, timestamptz),
  public.nohut_heard_reviews_view(uuid, text, bigint), public.nohut_agent_heard_reviews(text)
  from public, anon, authenticated, service_role;
grant execute on function public.nohut_review_heard(uuid, text, bigint, text, text, text, integer, timestamptz),
  public.nohut_heard_reviews_view(uuid, text, bigint) to authenticated;
grant execute on function public.nohut_agent_heard_reviews(text) to anon;

commit;
notify pgrst, 'reload schema';
