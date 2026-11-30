-- 41. The last fifteen minutes (2026-11-29): each card is claimed for a
--     closing push once at 15:00 left and once at 5:00, never twice; a card
--     first seen inside five minutes goes straight to stage 2; a posted or
--     far-off card is never claimed; moving the card to a new window resets it.
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-000000004101', 'closer@example.test'),
  ('00000000-0000-0000-0000-000000004102', 'poster@example.test');

insert into public.live_activity_tokens
  (token, user_id, kind, activity_id, day_key, prayer, ends_at, environment, opens_at)
values
  ('c-1', '00000000-0000-0000-0000-000000004101', 'update', 'a1', '2026-11-29', 'asr',
   '2026-11-30T00:21:00Z', 'sandbox', '2026-11-29T22:00:00Z'),
  ('c-2', '00000000-0000-0000-0000-000000004102', 'update', 'a2', '2026-11-29', 'asr',
   '2026-11-30T00:21:00Z', 'sandbox', '2026-11-29T22:00:00Z');

do $$
declare
  n int;
  r record;
begin
  -- 20 minutes out: nobody.
  select count(*) into n from public.claim_due_live_activity_closings('2026-11-30T00:01:00Z');
  if n <> 0 then raise exception 'claimed 20 minutes out (%)', n; end if;

  -- 14 minutes out: c-1 at stage 1, once.
  select count(*) into n from public.claim_due_live_activity_closings('2026-11-30T00:07:00Z')
   where stage = 1 and token = 'c-1';
  if n <> 1 then raise exception 'stage 1 not claimed (%)', n; end if;
  select count(*) into n from public.claim_due_live_activity_closings('2026-11-30T00:08:00Z');
  if n <> 0 then raise exception 'stage 1 claimed twice'; end if;

  -- 4 minutes out: stage 2, once.
  select count(*) into n from public.claim_due_live_activity_closings('2026-11-30T00:17:00Z')
   where stage = 2 and token = 'c-1';
  if n <> 1 then raise exception 'stage 2 not claimed'; end if;
  select count(*) into n from public.claim_due_live_activity_closings('2026-11-30T00:18:00Z');
  if n <> 0 then raise exception 'stage 2 claimed twice'; end if;

  -- Closed: nothing.
  select count(*) into n from public.claim_due_live_activity_closings('2026-11-30T00:22:00Z');
  if n <> 0 then raise exception 'claimed after the window closed'; end if;

  -- Moved into Maghrib: the stage starts over; first seen at 3 minutes left
  -- it goes straight to 2.
  update public.live_activity_tokens
     set prayer = 'maghrib', ends_at = '2026-11-30T01:53:00Z', opens_at = '2026-11-30T00:21:00Z'
   where token = 'c-1';
  select * into r from public.claim_due_live_activity_closings('2026-11-30T01:50:00Z')
   where token = 'c-1';
  if r.stage is distinct from 2::smallint or r.prayer <> 'maghrib' then
    raise exception 'a moved card did not start over: %', row_to_json(r);
  end if;
end $$;

-- Somebody who posted gets nothing.
set local role authenticated;
do $$
declare v_circle uuid;
begin
  perform set_config('request.jwt.claims',
    '{"sub":"00000000-0000-0000-0000-000000004102","role":"authenticated"}', true);
  select id into v_circle from public.create_circle('Closers', '🤝');
  insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at)
  values (gen_random_uuid(), '00000000-0000-0000-0000-000000004102', v_circle,
          '2026-11-29', 'asr', 'closeCall', now());
end $$;
reset role;
do $$
declare n int;
begin
  select count(*) into n from public.claim_due_live_activity_closings('2026-11-30T00:10:00Z')
   where token = 'c-2';
  if n <> 0 then raise exception 'a posted card was claimed'; end if;
end $$;

-- Only the service role may claim.
set local role authenticated;
do $$
begin
  perform public.claim_due_live_activity_closings();
  raise exception 'authenticated could claim closings';
exception when insufficient_privilege then
  null;
end $$;

rollback;
