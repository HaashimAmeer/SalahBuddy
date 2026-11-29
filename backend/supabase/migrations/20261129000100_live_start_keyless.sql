-- live-start without the service role key (2026-11-29).
--
-- The per-minute job used to call the live-start function with the project's
-- service role key, copied by hand into Vault. That key bypasses every RLS
-- policy, had to be re-pasted after a rotation, was one more manual step for
-- the production project, and — as a legacy JWT — stops working when Supabase
-- retires those keys (an sb_secret_ key is not a JWT, so the gateway's
-- verify_jwt would refuse it).
--
-- Now the database makes its own random token, once, and sends that. The
-- function asks the database whether a token is the right one
-- (live_start_token_ok, service_role only) and refuses anything else. The
-- token can do exactly one thing: ask for a pass the job would run within a
-- minute anyway. Nobody ever sees or handles it.
--
-- Vault keeps only `project_url`, which is not a secret.

-- A schema the API does not expose (PostgREST serves public/graphql_public),
-- with nothing granted on it to the API roles.
create schema if not exists internal;
revoke all on schema internal from public, anon, authenticated;

create table if not exists internal.live_start_token (
  singleton boolean primary key default true check (singleton),
  token     text not null check (length(token) >= 64),
  created_at timestamptz not null default now()
);
revoke all on internal.live_start_token from public, anon, authenticated;

-- Made once; a re-run never replaces it. gen_random_uuid() draws from the
-- server's CSPRNG: two of them give 244 random bits.
insert into internal.live_start_token (token)
values (replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''))
on conflict (singleton) do nothing;

-- The function's question. Null, empty or wrong is false — fail closed.
create or replace function public.live_start_token_ok(p_token text)
returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$
  select coalesce(p_token, '') <> ''
     and exists (select 1 from internal.live_start_token t where t.token = p_token);
$$;

revoke execute on function public.live_start_token_ok(text) from public, anon, authenticated;
grant execute on function public.live_start_token_ok(text) to service_role;

-- The tick, now sending the token. The "is anybody due" look is unchanged.
create or replace function public.kick_live_activity_starts()
returns text
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_url   text;
  v_token text;
begin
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
  select token into v_token from internal.live_start_token;
  begin
    select decrypted_secret into v_url from vault.decrypted_secrets where name = 'project_url';
  exception when others then
    return 'vault unavailable';
  end;
  if v_url is null then
    return 'vault secret project_url not set';
  end if;
  perform net.http_post(
    url     := v_url || '/functions/v1/live-start',
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'x-live-start-token', v_token),
    body    := '{}'::jsonb);
  return 'kicked';
end $$;

revoke execute on function public.kick_live_activity_starts() from public, anon, authenticated;
grant execute on function public.kick_live_activity_starts() to service_role;

-- The hand-pasted key is no longer read by anything. If one was stored, it
-- goes: a god-mode credential should not sit in a table nobody uses.
do $$
begin
  delete from vault.secrets where name = 'service_role_key';
exception when others then
  null;  -- no Vault here (the local test database): nothing to remove
end $$;
