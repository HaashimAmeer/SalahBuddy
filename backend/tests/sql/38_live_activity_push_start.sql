-- 38. Live Activity push-to-start (20261128000200): the phone uploads its
--     upcoming windows; the job claims exactly the people whose window just
--     opened — once — and never someone who posted, is resting, or has no
--     push-to-start token.
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-000000003801', 'due@example.test'),
  ('00000000-0000-0000-0000-000000003802', 'posted@example.test'),
  ('00000000-0000-0000-0000-000000003803', 'notoken@example.test');

set local role authenticated;

do $$
declare
  v_due    uuid := '00000000-0000-0000-0000-000000003801';
  v_posted uuid := '00000000-0000-0000-0000-000000003802';
  v_none   uuid := '00000000-0000-0000-0000-000000003803';
  v_circle uuid;
  v_code   text;
  v_open   double precision := extract(epoch from now() - interval '2 minutes');
  v_end    double precision := extract(epoch from now() + interval '2 hours');
  v_later  double precision := extract(epoch from now() + interval '5 hours');
  v_n      integer;
  v_day    text := to_char(now(), 'YYYY-MM-DD');
begin
  -- Each person uploads Asr (open now) and Maghrib (later).
  foreach v_n in array array[1,2,3] loop
    perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}',
      (array[v_due, v_posted, v_none])[v_n]), true);
    perform public.set_upcoming_windows(jsonb_build_array(
      jsonb_build_object('day_key', v_day, 'prayer', 'asr', 'opens_at', v_open, 'ends_at', v_end),
      jsonb_build_object('day_key', v_day, 'prayer', 'maghrib', 'opens_at', v_end, 'ends_at', v_later)));
  end loop;

  -- Everyone sees only their own rows.
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_due), true);
  if (select count(*) from public.upcoming_windows) <> 2 then
    raise exception 'a phone saw someone else''s prayer times';
  end if;
  -- A window a year away is ignored, not booked.
  perform public.set_upcoming_windows(jsonb_build_array(
    jsonb_build_object('day_key', v_day, 'prayer', 'asr', 'opens_at', v_open, 'ends_at', v_end),
    jsonb_build_object('day_key', v_day, 'prayer', 'maghrib', 'opens_at', v_end, 'ends_at', v_later),
    jsonb_build_object('day_key', '2027-11-28', 'prayer', 'fajr',
                       'opens_at', extract(epoch from now() + interval '365 days'),
                       'ends_at',  extract(epoch from now() + interval '365 days 1 hour'))));
  if (select count(*) from public.upcoming_windows) <> 2 then
    raise exception 'a far-future window was booked';
  end if;
  -- And the table can't be written directly.
  begin
    insert into public.upcoming_windows (user_id, day_key, prayer, opens_at, ends_at)
    values (v_due, v_day, 'isha', now(), now() + interval '1 hour');
    raise exception 'upcoming_windows accepted a direct insert';
  exception when insufficient_privilege then null;
  end;
  -- Nor can a client claim starts.
  begin
    perform public.claim_due_live_activity_starts();
    raise exception 'a client could claim starts';
  exception when insufficient_privilege then null;
  end;

  -- Two of them have push-to-start tokens; one of those has already posted Asr.
  perform public.register_live_activity_token(p_token => 'tok-due-0000000000000000', p_kind => 'start', p_environment => 'sandbox');
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_posted), true);
  perform public.register_live_activity_token(p_token => 'tok-posted-00000000000000', p_kind => 'start', p_environment => 'sandbox');
  select id, code into v_circle, v_code from public.create_circle('Posted', '✅');
  insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at)
  values (gen_random_uuid(), v_posted, v_circle, v_day, 'asr', 'onTime', now());
end $$;

reset role;
set local role service_role;

do $$
declare
  v_rows integer;
  v_user uuid;
begin
  select count(*), min(user_id::text)::uuid into v_rows, v_user
    from public.claim_due_live_activity_starts();
  if v_rows <> 1 or v_user <> '00000000-0000-0000-0000-000000003801' then
    raise exception 'expected exactly the due person, got % row(s)', v_rows;
  end if;
  -- Claimed once: the next tick finds nobody.
  if (select count(*) from public.claim_due_live_activity_starts()) <> 0 then
    raise exception 'a window was claimed twice';
  end if;
  -- Maghrib hasn't opened: not due.
  if exists (select 1 from public.upcoming_windows
              where prayer = 'maghrib' and started_at is not null) then
    raise exception 'a window was started before it opened';
  end if;
  -- And the tick is a no-op without anyone due (no vault needed to say so).
  if public.kick_live_activity_starts() <> 'nobody due' then
    raise exception 'the tick did work with nobody due';
  end if;
end $$;

reset role;
rollback;
