-- Journey backup (2026-11-27): a signed-in person's own history, so a reinstall
-- or a new phone gets everything back.
--
-- Two tables, both PRIVATE to their owner — nobody in a circle can read a
-- single row, and nothing here feeds any other table:
--
--   journey_state  one row per person: the profile (XP, level, streaks,
--                  badges, freezes, breaks) and settings, as the app's own
--                  JSON. Replaced whole on change; small.
--   journey_logs   one row per prayer log, so logging a prayer uploads one
--                  small row instead of a whole history.
--
-- The values are the app's Codable JSON, opaque to the server. Scoring stays
-- on the phone: XP and streaks are recomputed from the logs by GameEngine on
-- restore, the same as they always are, so editing a row cannot buy a score
-- anyone else sees (circle scoreboards read `posts`, never these tables).
--
-- On by default once signed in, with a toggle; turning it off deletes these
-- rows, and delete_account() removes them with everything else.
create table if not exists public.journey_state (
  user_id        uuid primary key references auth.users (id) on delete cascade,
  profile        jsonb not null,
  settings       jsonb not null,
  -- The app's backup format version, so a newer shape can be read carefully.
  schema_version integer not null default 1,
  updated_at     timestamptz not null default now(),
  -- A runaway client must not be able to park megabytes here.
  constraint journey_state_size check (pg_column_size(profile) + pg_column_size(settings) < 262144)
);

create table if not exists public.journey_logs (
  user_id    uuid not null references auth.users (id) on delete cascade,
  log_id     uuid not null,
  data       jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (user_id, log_id),
  constraint journey_logs_size check (pg_column_size(data) < 8192)
);

-- Restore reads a person's logs in one go; delta sync asks "changed since".
create index if not exists journey_logs_user_updated on public.journey_logs (user_id, updated_at);

comment on table public.journey_state is
  'Private per-user backup of profile + settings (app JSON). Owner-only. Not read by any circle surface.';
comment on table public.journey_logs is
  'Private per-user backup of prayer logs (app JSON), one row per log. Owner-only.';

alter table public.journey_state enable row level security;
alter table public.journey_logs  enable row level security;

drop policy if exists journey_state_owner on public.journey_state;
create policy journey_state_owner on public.journey_state
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

drop policy if exists journey_logs_owner on public.journey_logs;
create policy journey_logs_owner on public.journey_logs
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

-- Read and delete your own; write every column EXCEPT updated_at, which is the
-- server's clock (delta sync trusts it, so a client must not be able to set it).
revoke all on public.journey_state from anon, authenticated;
revoke all on public.journey_logs  from anon, authenticated;
grant select, delete on public.journey_state to authenticated;
grant select, delete on public.journey_logs  to authenticated;
grant insert (user_id, profile, settings, schema_version),
      update (profile, settings, schema_version)
  on public.journey_state to authenticated;
grant insert (user_id, log_id, data),
      update (data)
  on public.journey_logs to authenticated;

create or replace function public.journey_touch() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists journey_state_touch on public.journey_state;
create trigger journey_state_touch before insert or update on public.journey_state
  for each row execute function public.journey_touch();

drop trigger if exists journey_logs_touch on public.journey_logs;
create trigger journey_logs_touch before insert or update on public.journey_logs
  for each row execute function public.journey_touch();

-- delete_account() gains the two backup tables. Same body as its latest
-- definition (20260828000200, which added live_activity_tokens) otherwise; the backup goes first because it is the most personal thing here.
create or replace function public.delete_account() returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'sign in required' using errcode = 'SB401';
  end if;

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
