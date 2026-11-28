-- Where a shared spot is, roughly (2026-11-27), so the Circle tab can draw a
-- real map instead of pins at made-up positions.
--
-- PRIVACY is enforced here, not trusted to the client:
--   * Only a masjid or an on-the-go spot may carry a location. Home and Work
--     never do — a pin there says where somebody lives or works.
--   * The columns are numeric(_, 2): Postgres itself rounds to two decimal
--     places (~1.1 km of latitude), whatever a client sends. The exact spot
--     stays on the poster's phone.
alter table public.posts add column if not exists place_lat numeric(5, 2);
alter table public.posts add column if not exists place_lng numeric(6, 2);

alter table public.posts drop constraint if exists posts_place_coordinates_shape;
alter table public.posts add constraint posts_place_coordinates_shape check (
  (place_lat is null and place_lng is null)
  or (place_lat is not null and place_lng is not null
      -- coalesce: a NULL place_kind would make `in (...)` NULL, and a CHECK
      -- that evaluates to NULL PASSES — an untagged post could carry a pin.
      and coalesce(place_kind::text, '') in ('masjid', 'onTheGo')
      and place_lat between -90 and 90
      and place_lng between -180 and 180)
);

comment on column public.posts.place_lat is
  'Latitude to 2 decimals (~1 km). Only for masjid / onTheGo posts; never Home or Work.';
comment on column public.posts.place_lng is
  'Longitude to 2 decimals (~1 km). Only for masjid / onTheGo posts; never Home or Work.';

grant insert (place_lat, place_lng), update (place_lat, place_lng)
      on public.posts to authenticated;
