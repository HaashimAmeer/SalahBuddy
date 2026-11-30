-- The last fifteen minutes of a window, on a Lock Screen nobody opened
-- (2026-11-29).
--
-- The card turns apricot with an mm:ss countdown at 15:00 left and terracotta
-- at 5:00 (Sources/Shared/ClosingStage.swift). A Live Activity only re-renders
-- when it is updated or goes stale, and a card the app has not touched since
-- the window opened went stale long ago — so the server sends a fresh state at
-- each mark. This is the bookkeeping that makes each of those sends happen
-- ONCE per card per window, however many ticks overlap.
--
-- warned_ends_at + warned_stage, rather than a stage alone: a card MOVES from
-- window to window (20261129000200), and a stage remembered for Asr must not
-- silence Maghrib. A stage counts only while warned_ends_at is the row's
-- current ends_at, so moving the card resets it without anybody resetting it.

alter table public.live_activity_tokens
  add column if not exists warned_ends_at timestamptz,
  add column if not exists warned_stage smallint not null default 0
    check (warned_stage between 0 and 2);

-- Who is due a closing push now. 1 = the 15:00 mark, 2 = the 5:00 mark. A card
-- first seen inside the last five minutes goes straight to 2 (one push, the
-- right colour), never 1 then 2.
create or replace function public.claim_due_live_activity_closings(
  p_now   timestamptz default now(),
  p_limit integer     default 500
)
returns table (token text, user_id uuid, day_key text, prayer text,
               opens_at timestamptz, ends_at timestamptz, combined_with text,
               environment text, utc_offset integer, stage smallint)
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  return query
  with due as (
    select t.token as tok,
           (case when t.ends_at - p_now <= interval '5 minutes' then 2 else 1 end)::smallint as st
      from public.live_activity_tokens t
     where t.kind = 'update'
       and t.day_key is not null and t.prayer is not null and t.ends_at is not null
       and t.ends_at > p_now
       and t.ends_at - p_now <= interval '15 minutes'
       and (case when t.warned_ends_at = t.ends_at then t.warned_stage else 0 end)
           < (case when t.ends_at - p_now <= interval '5 minutes' then 2 else 1 end)
       -- Posted: the card ended on the phone ("Posted ✓" goes at once).
       and not exists (select 1 from public.posts p
                        where p.user_id = t.user_id and p.day_key = t.day_key
                          and p.prayer = t.prayer)
       and not exists (select 1 from public.excused_days e
                        where e.user_id = t.user_id and e.day_key = t.day_key)
     order by t.ends_at
     limit p_limit
       for update of t skip locked
  )
  update public.live_activity_tokens t
     set warned_ends_at = t.ends_at,
         warned_stage   = due.st
    from due
   where t.token = due.tok
  returning t.token, t.user_id, t.day_key, t.prayer::text, t.opens_at, t.ends_at,
            t.combined_with::text, t.environment, t.utc_offset, due.st;
end $$;

revoke execute on function public.claim_due_live_activity_closings(timestamptz, integer)
  from public, anon, authenticated;
grant execute on function public.claim_due_live_activity_closings(timestamptz, integer)
  to service_role;

-- The tick: unchanged, except a card due a closing push is also a reason to
-- call live-start. Still one cheap look per minute when nobody is due.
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
                                 where t.user_id = w.user_id and t.kind = 'start'))
     and not exists (select 1 from public.live_activity_tokens t
                      where t.kind = 'update' and t.ends_at > now()
                        and t.ends_at - now() <= interval '15 minutes'
                        and (case when t.warned_ends_at = t.ends_at then t.warned_stage else 0 end)
                            < (case when t.ends_at - now() <= interval '5 minutes' then 2 else 1 end)) then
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
