-- Travel mode for push-to-start (2026-11-28). A traveller prays Dhuhr + Asr
-- (and Maghrib + Isha) together, so the phone uploads ONE window for the pair
-- and names the folded prayer here; the start push then reads "Dhuhr + Asr"
-- and nobody gets a separate "Asr has come in".

alter table public.upcoming_windows
  add column if not exists combined_with public.prayer_kind;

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
    if v_open < now() - interval '1 day' or v_open > now() + interval '3 days' then
      continue;
    end if;
    insert into public.upcoming_windows (user_id, day_key, prayer, opens_at, ends_at, combined_with)
    values (v_uid, v_item ->> 'day_key', (v_item ->> 'prayer')::public.prayer_kind,
            v_open, v_end, nullif(v_item ->> 'combined_with', '')::public.prayer_kind)
    on conflict (user_id, day_key, prayer) do update
      set opens_at      = excluded.opens_at,
          ends_at       = excluded.ends_at,
          combined_with = excluded.combined_with,
          started_at    = case when upcoming_windows.opens_at = excluded.opens_at
                               then upcoming_windows.started_at end,
          updated_at    = now();
    v_keys := v_keys || ((v_item ->> 'day_key') || '|' || (v_item ->> 'prayer'));
    v_count := v_count + 1;
  end loop;

  delete from public.upcoming_windows
   where user_id = v_uid
     and (ends_at < now() - interval '1 day'
          or (started_at is null and not ((day_key || '|' || prayer::text) = any (v_keys))));
  return v_count;
end $$;

revoke execute on function public.set_upcoming_windows(jsonb) from public, anon;
grant execute on function public.set_upcoming_windows(jsonb) to authenticated;

-- The claim now also hands back the folded prayer. Its result type changes,
-- so it is dropped and recreated (same body otherwise).
drop function if exists public.claim_due_live_activity_starts(timestamptz, interval, integer);
create function public.claim_due_live_activity_starts(
  p_now   timestamptz default now(),
  p_late  interval    default interval '10 minutes',
  p_limit integer     default 2000
) returns table (user_id uuid, day_key text, prayer public.prayer_kind,
                 opens_at timestamptz, ends_at timestamptz,
                 combined_with public.prayer_kind)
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
  returning w.user_id, w.day_key, w.prayer, w.opens_at, w.ends_at, w.combined_with;
end $$;

revoke execute on function public.claim_due_live_activity_starts(timestamptz, interval, integer)
  from public, anon, authenticated;
grant execute on function public.claim_due_live_activity_starts(timestamptz, interval, integer)
  to service_role;
