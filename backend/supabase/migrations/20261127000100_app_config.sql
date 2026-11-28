-- Remote config (2026-11-27): the small set of things worth changing without
-- shipping a build — content (adhkar text, the daily good deeds), on/off
-- switches for whole features, and an announcement line.
--
-- One row per key, value is JSON. READ-ONLY for every client, signed in or
-- not: a solo user has no session and must still get a corrected adhkar text.
-- That makes this the one table the publishable key can read without a
-- session, so NOTHING private may ever be stored here. Writes happen from the
-- dashboard or with the service role only.
--
-- Deliberately NOT for scoring. Every phone scores every friend's posts with
-- the same pure functions (GameEngine); a remotely tuned XP value would reach
-- phones at different moments and the circle's scoreboards would disagree.
-- Scoring changes ship as builds.
create table if not exists public.app_config (
  key        text primary key,
  value      jsonb not null,
  -- Lowest app build (CFBundleVersion) the value applies to. Null = every
  -- build. Lets a new shape of value ship without breaking older apps.
  min_build  integer,
  updated_at timestamptz not null default now(),
  constraint app_config_key_shape check (key ~ '^[a-z][a-z0-9_.]{0,63}$')
);

comment on table public.app_config is
  'Remote config read by every client (anon included). Never put anything private here. Not for scoring.';

alter table public.app_config enable row level security;

drop policy if exists app_config_read on public.app_config;
create policy app_config_read on public.app_config
  for select to anon, authenticated using (true);

revoke all on public.app_config from anon, authenticated;
grant select on public.app_config to anon, authenticated;

create or replace function public.app_config_touch() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists app_config_touch on public.app_config;
create trigger app_config_touch before update on public.app_config
  for each row execute function public.app_config_touch();
