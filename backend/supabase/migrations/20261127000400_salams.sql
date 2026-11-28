-- "Say salam" (2026-11-27): a one-time welcome from a circle member to someone
-- who just joined. Replaces the demo's "+5 XP welcome", which sent nothing and
-- could not be made real without letting members hand each other XP — and XP
-- comes only from praying (every phone scores every post itself; a gift would
-- be a second, tradeable source of score in a race).
--
-- One row per (sender, recipient), ever: saying salam twice is the same salam.
-- The recipient reads their own (Today shows "Amira and Harun welcomed you");
-- the sender reads their own (so the button can say "Sent"). Nobody else sees
-- who greeted whom.
create table if not exists public.salams (
  sender_id    uuid not null references auth.users (id) on delete cascade,
  recipient_id uuid not null references auth.users (id) on delete cascade,
  circle_id    uuid not null references public.circles (id) on delete cascade,
  created_at   timestamptz not null default now(),
  primary key (sender_id, recipient_id),
  constraint salams_not_self check (sender_id <> recipient_id)
);

create index if not exists salams_recipient_idx on public.salams (recipient_id, created_at desc);

alter table public.salams enable row level security;

drop policy if exists salams_read_own on public.salams;
create policy salams_read_own on public.salams
  for select to authenticated
  using (recipient_id = auth.uid() or sender_id = auth.uid());

-- Read only; writes go through record_salam, which checks the circle.
revoke all on public.salams from anon, authenticated;
grant select on public.salams to authenticated;

-- Returns true when a new salam was recorded, false when this sender already
-- greeted this person (not an error: the button just says "Sent").
create or replace function public.record_salam(p_recipient uuid)
returns boolean
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_uid      uuid := auth.uid();
  v_circle   uuid;
  v_inserted int;
begin
  if v_uid is null then
    raise exception 'sign in required' using errcode = 'SB401';
  end if;
  if p_recipient = v_uid then
    raise exception 'cannot greet yourself' using errcode = 'SB400';
  end if;
  select circle_id into v_circle from public.circle_members where user_id = v_uid;
  if v_circle is null then
    raise exception 'not in a circle' using errcode = 'SB404', hint = 'no_circle';
  end if;
  if not exists (
    select 1 from public.circle_members where user_id = p_recipient and circle_id = v_circle
  ) then
    raise exception 'recipient is not in your circle' using errcode = 'SB403';
  end if;

  insert into public.salams (sender_id, recipient_id, circle_id)
  values (v_uid, p_recipient, v_circle)
  on conflict (sender_id, recipient_id) do nothing;
  get diagnostics v_inserted = row_count;
  return v_inserted > 0;
end $$;

revoke execute on function public.record_salam(uuid) from public, anon;
grant execute on function public.record_salam(uuid) to authenticated;

-- delete_account() gains salams (both directions). Same body as
-- 20261127000300 otherwise.
create or replace function public.delete_account() returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'sign in required' using errcode = 'SB401';
  end if;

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
