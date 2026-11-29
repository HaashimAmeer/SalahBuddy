-- Exact pins for public places (2026-11-28).
--
-- A masjid is a public place, and so is a spot somebody deliberately SAVED and
-- NAMED ("UW prayer room"). For those, a post may now carry the place's exact
-- saved pin, so friends see "🕌 MAPS Redmond" where it really is. Everything
-- else keeps 20261127000200's rule: ~1 km, never Home or Work.
--
-- What the client sends for a precise post is the SAVED PLACE's pin, never the
-- phone's GPS fix — it says what a public map would say, not where somebody was
-- standing. An unnamed on-the-go tag is "wherever I happened to be" and stays
-- fuzzy, because a pin there plus a timestamp and a photo is a daily record of
-- somebody's movements.
--
-- PRIVACY is still enforced here, not trusted to the client:
--   * place_precise may only be true on a masjid or on-the-go post.
--   * Without place_precise, a coordinate must already be rounded to two
--     decimal places. (The columns used to round silently as numeric(_, 2);
--     they now hold ~1 m, so the CHECK does that job — and REFUSES rather
--     than rounds, so a client that forgot would find out instead of leaking.)
--   * Work never carries a coordinate; Home only a rounded grid point (an
--     opt-in "home area"), never a precise one.

alter table public.posts add column if not exists place_precise boolean not null default false;

-- Home AREAS (opt-in per person, asked on their first Home post): a Home post
-- may now carry a location, but only ever a grid point — the ~1 km square the
-- home is in, never the house. The precision CHECK below forbids
-- place_precise on Home, so a Home coordinate must be rounded to 2 decimals.
-- The square never moves however many times somebody posts from home, so
-- there is nothing to average. Work still never carries a location.
alter table public.posts drop constraint if exists posts_place_coordinates_shape;
alter table public.posts add constraint posts_place_coordinates_shape check (
  (place_lat is null and place_lng is null)
  or (place_lat is not null and place_lng is not null
      and coalesce(place_kind::text, '') in ('masjid', 'onTheGo', 'home')
      and place_lat between -90 and 90
      and place_lng between -180 and 180)
);

alter table public.posts alter column place_lat type numeric(8, 5);
alter table public.posts alter column place_lng type numeric(9, 5);

alter table public.posts drop constraint if exists posts_place_precision;
alter table public.posts add constraint posts_place_precision check (
  (not place_precise
     and (place_lat is null or place_lat = round(place_lat, 2))
     and (place_lng is null or place_lng = round(place_lng, 2)))
  or (place_precise
      and coalesce(place_kind::text, '') in ('masjid', 'onTheGo')
      and place_lat is not null and place_lng is not null)
);

comment on column public.posts.place_precise is
  'True when place_lat/lng is a saved masjid or a saved, named spot''s exact pin. Otherwise the pin is rounded to 2 decimals (~1 km).';
comment on column public.posts.place_lat is
  'Latitude. Exact only when place_precise (masjid / named saved spot); otherwise rounded to 2 decimals. Never Home or Work.';
comment on column public.posts.place_lng is
  'Longitude. Exact only when place_precise (masjid / named saved spot); otherwise rounded to 2 decimals. Never Home or Work.';

grant insert (place_precise), update (place_precise) on public.posts to authenticated;
