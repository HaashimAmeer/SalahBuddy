-- 2026-11-29 — ONE Live Activity that moves from window to window.
--
-- Until now every window got its own card: push-to-start at each opening,
-- and nothing on the server ended the last one, so a phone left alone all
-- day collected a stack of "window closed" cards. Now the card already on a
-- Lock Screen is UPDATED into the next window (the content state carries the
-- window — PrayerWindowAttributes.current on the device), and a fresh card is
-- pushed only when there is none to move, or the one there is too old for iOS
-- to keep (it retires an activity ~8h after it starts).
--
-- For that the server has to know, per running card: the WHOLE window it is
-- about now (a friend's post pushes the window back in the content state, so
-- the card is never snapped back to the one it started for), and when the card
-- was born (its age, which the re-registration delete+insert would otherwise
-- reset).

alter table public.live_activity_tokens
  add column if not exists opens_at      timestamptz,
  add column if not exists combined_with public.prayer_kind,
  add column if not exists born_at       timestamptz not null default now();

comment on column public.live_activity_tokens.born_at is
  'When the activity behind an update token started — kept across token '
  'rotation and window moves. live-start replaces a card older than ~7h '
  'rather than moving it, because iOS retires it at 8h.';

-- The old signature is dropped so the new one (two more defaulted params) is
-- the only candidate: an older build's call, which names only the first eight,
-- resolves to it unchanged.
drop function if exists public.register_live_activity_token(text, text, text, text,
                                                            public.prayer_kind, timestamptz,
                                                            text, int);

create function public.register_live_activity_token(
  p_token         text,
  p_kind          text,
  p_activity_id   text default null,
  p_day_key       text default null,
  p_prayer        public.prayer_kind default null,
  p_ends_at       timestamptz default null,
  p_environment   text default null,
  p_utc_offset    int default null,
  p_opens_at      timestamptz default null,
  p_combined_with public.prayer_kind default null
) returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_uid      uuid := auth.uid();
  v_kind     text := lower(btrim(coalesce(p_kind, '')));
  v_activity text := nullif(btrim(coalesce(p_activity_id, '')), '');
  v_born     timestamptz;
begin
  if v_uid is null then
    raise exception 'sign in required' using errcode = 'SB401';
  end if;
  if p_token is null or btrim(p_token) = '' then
    raise exception 'a push token is required' using errcode = 'SB400', hint = 'bad_token';
  end if;
  if char_length(p_token) > 400 then
    raise exception 'push token too long' using errcode = 'SB400', hint = 'bad_token';
  end if;
  if v_kind not in ('start', 'update') then
    raise exception 'kind must be start or update'
      using errcode = 'SB400', hint = 'bad_kind';
  end if;
  if v_kind = 'update' and (p_day_key is null or p_prayer is null) then
    raise exception 'an activity token must name its window'
      using errcode = 'SB400', hint = 'bad_window';
  end if;
  if v_kind = 'start' and (p_day_key is not null or p_prayer is not null) then
    raise exception 'a push-to-start token names no window'
      using errcode = 'SB400', hint = 'bad_window';
  end if;

  -- The card's birth survives this re-registration: same token (a window
  -- move re-registers it) or same activity (ActivityKit rotated the token).
  select min(born_at) into v_born
    from public.live_activity_tokens
   where token = p_token
      or (v_activity is not null and user_id = v_uid and kind = 'update'
          and activity_id = v_activity);

  -- Whoever holds the token owns the row.
  delete from public.live_activity_tokens where token = p_token;

  -- One row per ACTIVITY, never per (person, window) — see 20260828000200 for
  -- why the wider delete would unsubscribe a second phone on the account.
  if v_kind = 'update' and v_activity is not null then
    delete from public.live_activity_tokens
     where user_id = v_uid and kind = 'update'
       and activity_id = v_activity
       and token <> p_token;
  end if;

  insert into public.live_activity_tokens
    (token, user_id, kind, activity_id, day_key, prayer, ends_at,
     environment, utc_offset, opens_at, combined_with, born_at)
  values
    (p_token, v_uid, v_kind, v_activity,
     case when v_kind = 'update' then p_day_key end,
     case when v_kind = 'update' then p_prayer end,
     case when v_kind = 'update' then p_ends_at end,
     coalesce(nullif(btrim(p_environment), ''), 'production'),
     case when p_utc_offset between -50400 and 50400 then p_utc_offset end,
     case when v_kind = 'update' then p_opens_at end,
     case when v_kind = 'update' then p_combined_with end,
     coalesce(v_born, now()));
end $$;

comment on function public.register_live_activity_token(text, text, text, text,
                                                        public.prayer_kind, timestamptz,
                                                        text, int, timestamptz,
                                                        public.prayer_kind) is
  'Claims an ActivityKit push token for the calling user, whoever held it '
  'before. kind is start (push-to-start, names no window) or update (one '
  'running activity, names the window it is about NOW). born_at survives '
  're-registration.';

revoke execute on function public.register_live_activity_token(text, text, text, text,
                                                               public.prayer_kind, timestamptz,
                                                               text, int, timestamptz,
                                                               public.prayer_kind)
  from public, anon;
grant  execute on function public.register_live_activity_token(text, text, text, text,
                                                               public.prayer_kind, timestamptz,
                                                               text, int, timestamptz,
                                                               public.prayer_kind)
  to authenticated;
