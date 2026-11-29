-- 33. Remote config (20261127000100) and rounded post coordinates (…0200).
--
--   * app_config: anyone can read, nobody but the service role can write.
--   * place_lat / place_lng: rounded to 2 decimals by the column itself, and
--     refused on Home and Work posts.
\set ON_ERROR_STOP on
begin;

insert into public.app_config (key, value) values
  ('features', '{"liveActivities": true}'),
  ('announcement', '{"text": "Ramadan Mubarak"}');

-- Anonymous readers see it; they cannot change it.
set local role anon;
do $$
begin
  if (select count(*) from public.app_config) <> 2 then
    raise exception 'anon could not read app_config';
  end if;
  begin
    insert into public.app_config (key, value) values ('evil', '{}');
    raise exception 'anon wrote app_config';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.app_config set value = '{}' where key = 'features';
    raise exception 'anon updated app_config';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

set local role authenticated;
do $$
begin
  if (select count(*) from public.app_config) <> 2 then
    raise exception 'a signed-in user could not read app_config';
  end if;
  begin
    delete from public.app_config;
    raise exception 'a signed-in user deleted app_config';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

do $$
begin
  begin
    insert into public.app_config (key, value) values ('Bad Key!', '{}');
    raise exception 'accepted a malformed key';
  exception when check_violation then null;
  end;
end $$;

-- Coordinates.
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-000000003301', 'mapper@example.test');

set local role authenticated;
do $$
declare
  v_user   uuid := '00000000-0000-0000-0000-000000003301';
  v_spot   uuid := '00000000-0000-0000-0000-0000000033a1';
  v_circle uuid;
  v_code   text;
begin
  perform set_config('request.jwt.claims',
    format('{"sub":"%s","role":"authenticated"}', v_user), true);
  select id, code into v_circle, v_code from public.create_circle('Maps', '🗺️');

  -- An unflagged exact spot is REFUSED (20261128000100 — it used to be
  -- rounded silently; place_precise is now the only way to send one).
  begin
    insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at,
                              place_label, place_kind, place_lat, place_lng)
    values (gen_random_uuid(), v_user, v_circle, '2026-11-27', 'fajr', 'onTime', now(),
            '🕌 Masjid', 'masjid', 47.613456, -122.331789);
    raise exception 'an unflagged exact pin was accepted';
  exception when check_violation then null;
  end;
  insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at,
                            place_label, place_kind, place_lat, place_lng)
  values (v_spot, v_user, v_circle, '2026-11-27', 'dhuhr', 'onTime', now(),
          '🕌 Masjid', 'masjid', 47.61, -122.33);

  -- Work never carries a location. (Home may carry a rounded AREA since
  -- 20261128000100 — 37_exact_public_places.sql covers it.)
  begin
    insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at,
                              place_kind, place_lat, place_lng)
    values (gen_random_uuid(), v_user, v_circle, '2026-11-27', 'asr', 'onTime', now(),
            'work', 47.61, -122.33);
    raise exception 'a Work post carried a location';
  exception when check_violation then null;
  end;
  begin
    update public.posts set place_kind = 'work' where id = v_spot;
    raise exception 'a post with a location became Work';
  exception when check_violation then null;
  end;
  -- Half a coordinate is refused.
  begin
    update public.posts set place_lng = null where id = v_spot;
    raise exception 'accepted a latitude without a longitude';
  exception when check_violation then null;
  end;
  -- An untagged post has none.
  begin
    insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at,
                              place_lat, place_lng)
    values (gen_random_uuid(), v_user, v_circle, '2026-11-27', 'maghrib', 'onTime', now(),
            47.61, -122.33);
    raise exception 'an untagged post carried a location';
  exception when check_violation then null;
  end;
end $$;
reset role;

rollback;
