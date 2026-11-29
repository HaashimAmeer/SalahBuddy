-- 37. Exact pins for public places (20261128000100): a masjid or a named saved
--     spot may share its exact pin when it says so; everything else is still
--     ~1 km, and Home / Work still carry nothing.
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-000000003701', 'pins@example.test');

set local role authenticated;

do $$
declare
  v_me     uuid := '00000000-0000-0000-0000-000000003701';
  v_circle uuid;
  v_code   text;
begin
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_me), true);
  select id, code into v_circle, v_code from public.create_circle('Pins', '📍');

  -- A masjid, exact.
  insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at,
                            place_kind, place_label, place_lat, place_lng, place_precise)
  values ('00000000-0000-0000-0000-0000000037a1', v_me, v_circle, '2026-11-28', 'fajr', 'onTime', now(),
          'masjid', '🕌 MAPS Redmond', 47.67391, -122.11982, true);
  if (select place_lat from public.posts where id = '00000000-0000-0000-0000-0000000037a1') <> 47.67391 then
    raise exception 'a precise masjid pin was not kept exact';
  end if;

  -- A named saved spot (on the go + precise), exact.
  insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at,
                            place_kind, place_label, place_lat, place_lng, place_precise)
  values ('00000000-0000-0000-0000-0000000037a2', v_me, v_circle, '2026-11-28', 'dhuhr', 'onTime', now(),
          'onTheGo', '📌 UW prayer room', 47.65544, -122.30750, true);

  -- An ordinary on-the-go post, rounded: fine.
  insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at,
                            place_kind, place_label, place_lat, place_lng)
  values ('00000000-0000-0000-0000-0000000037a3', v_me, v_circle, '2026-11-28', 'asr', 'onTime', now(),
          'onTheGo', '📍 Capitol Hill', 47.62, -122.32);

  -- ...but an exact pin WITHOUT place_precise is refused, not rounded.
  begin
    insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at,
                              place_kind, place_label, place_lat, place_lng)
    values ('00000000-0000-0000-0000-0000000037a4', v_me, v_circle, '2026-11-28', 'maghrib', 'onTime', now(),
            'onTheGo', '📍 Capitol Hill', 47.62345, -122.32111);
    raise exception 'an unflagged exact pin was accepted';
  exception when check_violation then null;
  end;

  -- A Home AREA (rounded grid point) is allowed...
  insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at,
                            place_kind, place_label, place_lat, place_lng)
  values ('00000000-0000-0000-0000-0000000037a6', v_me, v_circle, '2026-11-28', 'isha', 'onTime', now(),
          'home', '🏠 Home · Education Hill', 47.68, -122.12);
  -- ...an exact Home pin is not...
  begin
    insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at,
                              place_kind, place_label, place_lat, place_lng)
    values ('00000000-0000-0000-0000-0000000037a7', v_me, v_circle, '2026-11-27', 'isha', 'onTime', now(),
            'home', '🏠 Home', 47.68123, -122.12456);
    raise exception 'an exact Home pin was accepted';
  exception when check_violation then null;
  end;
  -- ...and Work carries nothing at all.
  begin
    insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at,
                              place_kind, place_label, place_lat, place_lng)
    values ('00000000-0000-0000-0000-0000000037a8', v_me, v_circle, '2026-11-27', 'dhuhr', 'onTime', now(),
            'work', '💼 Work', 47.68, -122.12);
    raise exception 'a Work post carried a location';
  exception when check_violation then null;
  end;

  -- place_precise on Home is refused (a Home location is only ever an area).
  begin
    insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at,
                              place_kind, place_label, place_lat, place_lng, place_precise)
    values ('00000000-0000-0000-0000-0000000037a5', v_me, v_circle, '2026-11-28', 'isha', 'onTime', now(),
            'home', '🏠 Home', 47.60000, -122.30000, true);
    raise exception 'a precise pin on a Home post was accepted';
  exception when check_violation then null;
  end;

  -- precise with no coordinate is meaningless and refused.
  begin
    update public.posts set place_lat = null, place_lng = null
     where id = '00000000-0000-0000-0000-0000000037a1';
    raise exception 'a precise post lost its pin and was accepted';
  exception when check_violation then null;
  end;

  -- Turning precise off on an exact pin is refused until it is rounded.
  begin
    update public.posts set place_precise = false
     where id = '00000000-0000-0000-0000-0000000037a2';
    raise exception 'an exact pin was left behind when precise was cleared';
  exception when check_violation then null;
  end;
  update public.posts set place_precise = false, place_lat = 47.66, place_lng = -122.31
   where id = '00000000-0000-0000-0000-0000000037a2';
end $$;

rollback;
