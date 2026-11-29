-- 40. One Live Activity that moves (2026-11-29).
--
--     (a) an update token stores the whole window it is about now;
--     (b) born_at — the card's age, which decides move vs replace — survives
--         re-registering the same token into a new window AND a rotation to a
--         new token for the same activity;
--     (c) an older build's call (the first eight params only) still resolves.
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-000000004001', 'mover@example.test');

set local role authenticated;

do $$
declare
  v_uid  uuid := '00000000-0000-0000-0000-000000004001';
  v_born timestamptz;
  r      record;
begin
  perform set_config('request.jwt.claims',
    format('{"sub":"%s","role":"authenticated"}', v_uid), true);

  perform public.register_live_activity_token(
    p_token => 'tok-a', p_kind => 'update', p_activity_id => 'act-1',
    p_day_key => '2026-11-29', p_prayer => 'asr',
    p_ends_at => '2026-11-29T16:30:00Z', p_environment => 'sandbox',
    p_utc_offset => 0, p_opens_at => '2026-11-29T14:00:00Z',
    p_combined_with => null);

  select * into r from public.live_activity_tokens where token = 'tok-a';
  if r.opens_at is distinct from '2026-11-29T14:00:00Z'::timestamptz
     or r.prayer <> 'asr' then
    raise exception '(a) the window was not stored: %', row_to_json(r);
  end if;
  v_born := r.born_at;

  -- Pretend the card is two hours old.
  reset role;
  update public.live_activity_tokens set born_at = now() - interval '2 hours'
   where token = 'tok-a';
  set local role authenticated;
  perform set_config('request.jwt.claims',
    format('{"sub":"%s","role":"authenticated"}', v_uid), true);

  -- (b) moved into Maghrib: same token, new window.
  perform public.register_live_activity_token(
    p_token => 'tok-a', p_kind => 'update', p_activity_id => 'act-1',
    p_day_key => '2026-11-29', p_prayer => 'maghrib',
    p_ends_at => '2026-11-29T18:00:00Z', p_opens_at => '2026-11-29T16:30:00Z');
  select * into r from public.live_activity_tokens where token = 'tok-a';
  if r.prayer <> 'maghrib' or r.born_at > now() - interval '1 hour' then
    raise exception '(b) moving the card reset its age or lost the window: %', row_to_json(r);
  end if;

  -- (b) ActivityKit rotated the token for the same activity.
  perform public.register_live_activity_token(
    p_token => 'tok-b', p_kind => 'update', p_activity_id => 'act-1',
    p_day_key => '2026-11-29', p_prayer => 'maghrib',
    p_ends_at => '2026-11-29T18:00:00Z');
  select * into r from public.live_activity_tokens where token = 'tok-b';
  if r.born_at > now() - interval '1 hour' then
    raise exception '(b) a rotated token reset the card''s age';
  end if;
  if exists (select 1 from public.live_activity_tokens where token = 'tok-a') then
    raise exception '(b) the rotated-out token was kept';
  end if;

  -- (c) a call naming only the original eight params.
  perform public.register_live_activity_token(
    'tok-c', 'update', 'act-2', '2026-11-29', 'isha',
    '2026-11-29T23:00:00Z', 'production', 0);
  select * into r from public.live_activity_tokens where token = 'tok-c';
  if r.opens_at is not null or r.born_at is null then
    raise exception '(c) an older build''s registration did not land cleanly';
  end if;
end $$;

rollback;
