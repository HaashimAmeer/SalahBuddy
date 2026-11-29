-- Live Activity push-to-start (2026-11-28).
--
-- iOS starts a Live Activity two ways: from the app while it is open, or from
-- a push. Until now only the first existed, so a prayer that came in while the
-- app was closed showed nothing on the Lock Screen. The phone already hands us
-- a push-to-start token (live_activity_tokens, kind 'start'); what the server
-- lacked was WHEN to use it, because every phone computes its own prayer
-- times. So each phone now tells us its next ~2 days of windows — times only,
-- never a location — and a job every minute starts the card for whoever's
-- window just opened, unless they have already posted or are resting.
--
--   upcoming_windows                 the times, one row per (person, day, prayer)
--   set_upcoming_windows(jsonb)      the phone's upload (replaces its own rows)
--   mark_window_started(day, prayer) the phone started the card itself: don't push
--   claim_due_live_activity_starts() service_role: who is due NOW, claimed once
--   kick_live_activity_starts()      the per-minute tick; calls the edge function
--                                    only when somebody is actually due

create table if not exists public.upcoming_windows (
  user_id    uuid not null references auth.users (id) on delete cascade,
  day_key    text not null check (day_key ~ '^\d{4}-\d{2}-\d{2}$'),
  prayer     public.prayer_kind not null,
  opens_at   timestamptz not null,
  ends_at    timestamptz not null,
  -- Set once the card is up (by the job, or by the phone itself), so nobody
  -- is ever started twice for one window.
  started_at timestamptz,
  updated_at timestamptz not null default now(),
  primary key (user_id, day_key, prayer),
  check (ends_at > opens_at),
  check (ends_at - opens_at <= interval '20 hours')
);

-- The job's one question: "whose window opened in the last few minutes and
-- hasn't started?" Partial, so it stays tiny however many rows there are.
create index if not exists upcoming_windows_due_idx
  on public.upcoming_windows (opens_at) where started_at is null;

alter table public.upcoming_windows enable row level security;

drop policy if exists upcoming_windows_owner_select on public.upcoming_windows;
create policy upcoming_windows_owner_select on public.upcoming_windows
  for select to authenticated using (user_id = auth.uid());
drop policy if exists upcoming_windows_owner_delete on public.upcoming_windows;
create policy upcoming_windows_owner_delete on public.upcoming_windows
  for delete to authenticated using (user_id = auth.uid());

-- Read and delete your own; every write goes through the RPCs below, which
-- validate the shape. (Supabase's default grants are revoked for real.)
revoke all on public.upcoming_windows from anon, authenticated;
grant select, delete on public.upcoming_windows to authenticated;

-- ---------------------------------------------------------------------------
-- The phone's upload. Replaces the caller's not-yet-started rows with the
-- given set; keeps `started_at` on a window that is re-sent unchanged.
-- p_windows: [{ "day_key": "2026-11-28", "prayer": "asr",
--               "opens_at": 1795900000, "ends_at": 1795908400 }, ...]
-- (seconds since 1970, like every instant on the Live Activity wire)
create or replace function public.set_upcoming_windows(p_windows jsonb)
returns integer
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_uid   uuid := auth.uid();
  v_count integer := 0;
  v_item  jsonb;
  v_open  timestamptz;
  v_end   timestamptz;
  v_keys  text[] := array[]::text[];
begin
  if v_uid is null then
    raise exception 'sign in required' using errcode = 'SB401';
  end if;
  if p_windows is null or jsonb_typeof(p_windows) <> 'array' then
    raise exception 'windows must be an array' using errcode = 'SB400';
  end if;
  if jsonb_array_length(p_windows) > 15 then
    raise exception 'too many windows' using errcode = 'SB400';
  end if;

  for v_item in select * from jsonb_array_elements(p_windows) loop
    v_open := to_timestamp((v_item ->> 'opens_at')::double precision);
    v_end  := to_timestamp((v_item ->> 'ends_at')::double precision);
    -- Only the near future (and a window already open): a phone with a wrong
    -- clock must not book pushes for next year.
    if v_open < now() - interval '1 day' or v_open > now() + interval '3 days' then
      continue;
    end if;
    insert into public.upcoming_windows (user_id, day_key, prayer, opens_at, ends_at)
    values (v_uid, v_item ->> 'day_key', (v_item ->> 'prayer')::public.prayer_kind,
            v_open, v_end)
    on conflict (user_id, day_key, prayer) do update
      set opens_at   = excluded.opens_at,
          ends_at    = excluded.ends_at,
          -- A window that moved (new city, new method) is a new window.
          started_at = case when upcoming_windows.opens_at = excluded.opens_at
                            then upcoming_windows.started_at end,
          updated_at = now();
    v_keys := v_keys || ((v_item ->> 'day_key') || '|' || (v_item ->> 'prayer'));
    v_count := v_count + 1;
  end loop;

  -- Rows the phone no longer lists are gone (it moved, or the schedule
  -- changed); old ones are pruned as they pass.
  delete from public.upcoming_windows
   where user_id = v_uid
     and (ends_at < now() - interval '1 day'
          or (started_at is null and not ((day_key || '|' || prayer::text) = any (v_keys))));
  return v_count;
end $$;

revoke execute on function public.set_upcoming_windows(jsonb) from public, anon;
grant execute on function public.set_upcoming_windows(jsonb) to authenticated;

-- The phone put the card up itself (the app was open as the window came in):
-- the job must not start a second one.
create or replace function public.mark_window_started(p_day_key text, p_prayer public.prayer_kind)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null then
    raise exception 'sign in required' using errcode = 'SB401';
  end if;
  update public.upcoming_windows
     set started_at = coalesce(started_at, now())
   where user_id = auth.uid() and day_key = p_day_key and prayer = p_prayer;
end $$;

revoke execute on function public.mark_window_started(text, public.prayer_kind) from public, anon;
grant execute on function public.mark_window_started(text, public.prayer_kind) to authenticated;

-- ---------------------------------------------------------------------------
-- Who is due right now — CLAIMED, so two overlapping ticks never double-start.
--
-- Due means: the window opened within the last `p_late` (a card for a prayer
-- that opened an hour ago is not "it's time"), it is still open, it hasn't
-- started, the person hasn't posted it in any circle, isn't resting that day,
-- and has a push-to-start token to send to.
create or replace function public.claim_due_live_activity_starts(
  p_now   timestamptz default now(),
  p_late  interval    default interval '10 minutes',
  p_limit integer     default 2000
) returns table (user_id uuid, day_key text, prayer public.prayer_kind,
                 opens_at timestamptz, ends_at timestamptz)
language plpgsql security definer set search_path = public, pg_temp
as $$
#variable_conflict use_column
begin
  return query
  with due as (
    select w.user_id, w.day_key, w.prayer
      from public.upcoming_windows w
     where w.started_at is null
       and w.opens_at <= p_now
       and w.opens_at >  p_now - p_late
       and w.ends_at  >  p_now
       and not exists (select 1 from public.posts p
                        where p.user_id = w.user_id and p.day_key = w.day_key
                          and p.prayer = w.prayer)
       and not exists (select 1 from public.excused_days e
                        where e.user_id = w.user_id and e.day_key = w.day_key)
       and exists (select 1 from public.live_activity_tokens t
                    where t.user_id = w.user_id and t.kind = 'start')
     order by w.opens_at
     limit p_limit
       for update of w skip locked
  )
  update public.upcoming_windows w
     set started_at = p_now
    from due
   where w.user_id = due.user_id and w.day_key = due.day_key and w.prayer = due.prayer
  returning w.user_id, w.day_key, w.prayer, w.opens_at, w.ends_at;
end $$;

revoke execute on function public.claim_due_live_activity_starts(timestamptz, interval, integer)
  from public, anon, authenticated;
grant execute on function public.claim_due_live_activity_starts(timestamptz, interval, integer)
  to service_role;

-- ---------------------------------------------------------------------------
-- The every-minute tick. Cheap by design: one indexed look at the due rows,
-- and the edge function is called ONLY when somebody is due — most minutes
-- cost nothing beyond that look.
--
-- It needs two Vault secrets, set once per project (never in this repo):
--   select vault.create_secret('https://<ref>.supabase.co', 'project_url');
--   select vault.create_secret('<service role key>', 'service_role_key');
-- Without them it does nothing (and says so in the cron log).
create or replace function public.kick_live_activity_starts()
returns text
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_url text;
  v_key text;
begin
  -- The same rules the claim applies, so a minute where the only open
  -- windows belong to people who already posted (or can't receive a push)
  -- costs no function call.
  if not exists (select 1 from public.upcoming_windows w
                  where w.started_at is null
                    and w.opens_at <= now() and w.opens_at > now() - interval '10 minutes'
                    and w.ends_at > now()
                    and not exists (select 1 from public.posts p
                                     where p.user_id = w.user_id and p.day_key = w.day_key
                                       and p.prayer = w.prayer)
                    and not exists (select 1 from public.excused_days e
                                     where e.user_id = w.user_id and e.day_key = w.day_key)
                    and exists (select 1 from public.live_activity_tokens t
                                 where t.user_id = w.user_id and t.kind = 'start')) then
    return 'nobody due';
  end if;
  begin
    select decrypted_secret into v_url from vault.decrypted_secrets where name = 'project_url';
    select decrypted_secret into v_key from vault.decrypted_secrets where name = 'service_role_key';
  exception when others then
    return 'vault unavailable';
  end;
  if v_url is null or v_key is null then
    return 'vault secrets project_url / service_role_key not set';
  end if;
  perform net.http_post(
    url     := v_url || '/functions/v1/live-start',
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'Authorization', 'Bearer ' || v_key),
    body    := '{}'::jsonb);
  return 'kicked';
end $$;

revoke execute on function public.kick_live_activity_starts() from public, anon, authenticated;
grant execute on function public.kick_live_activity_starts() to service_role;

-- Schedule it, where pg_cron and pg_net exist (the hosted project). A plain
-- Postgres — the local test database — has neither, and that is fine: the
-- functions above are tested directly.
do $$
begin
  begin
    create extension if not exists pg_cron;
    create extension if not exists pg_net with schema extensions;
  exception when others then
    raise notice 'pg_cron / pg_net unavailable here (%), skipping the schedule', sqlerrm;
    return;
  end;
  if exists (select 1 from cron.job where jobname = 'live-activity-start') then
    perform cron.unschedule('live-activity-start');
  end if;
  perform cron.schedule('live-activity-start', '* * * * *',
                        'select public.kick_live_activity_starts()');
end $$;

-- ---------------------------------------------------------------------------
-- delete_account() gains upcoming_windows. Same body as 20261127000400
-- otherwise — every earlier line carried forward.
create or replace function public.delete_account() returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'sign in required' using errcode = 'SB401';
  end if;

  delete from public.upcoming_windows  where user_id = v_uid;
  delete from public.salams            where sender_id = v_uid or recipient_id = v_uid;
  delete from public.journey_logs      where user_id = v_uid;
  delete from public.journey_state     where user_id = v_uid;
  delete from public.live_activity_tokens where user_id = v_uid;
  delete from public.nudges            where sender_id = v_uid or recipient_id = v_uid;
  delete from public.devices           where user_id = v_uid;
  delete from public.custom_challenges where created_by = v_uid;
  delete from public.recovery_weeks    where user_id = v_uid;
  delete from public.excused_days      where user_id = v_uid;
  delete from public.posts             where user_id = v_uid;   -- tombstones the photos
  delete from public.circle_members    where user_id = v_uid;
  delete from public.circle_departures where user_id = v_uid;   -- nothing left to purge
  delete from public.profiles          where id = v_uid;
end $$;

revoke execute on function public.delete_account() from public, anon;
grant execute on function public.delete_account() to authenticated;
