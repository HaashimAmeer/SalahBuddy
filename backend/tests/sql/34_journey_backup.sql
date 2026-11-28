-- 34. Journey backup (20261127000300).
--
--   * The owner reads and writes their own state and logs.
--   * Nobody else can read, write or delete a single row — not a circle-mate,
--     not anon.
--   * updated_at is the server's clock, not the client's.
--   * delete_account() removes the backup with everything else.
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-000000003401', 'owner@example.test'),
  ('00000000-0000-0000-0000-000000003402', 'friend@example.test');

-- The owner writes a backup.
set local role authenticated;
do $$
declare
  v_owner uuid := '00000000-0000-0000-0000-000000003401';
  v_log   uuid := '00000000-0000-0000-0000-0000000034a1';
begin
  perform set_config('request.jwt.claims',
    format('{"sub":"%s","role":"authenticated"}', v_owner), true);

  insert into public.journey_state (user_id, profile, settings)
  values (v_owner, '{"totalXP": 540, "streak": 7}', '{"madhab": "shafi"}');
  insert into public.journey_logs (user_id, log_id, data)
  values (v_owner, v_log, '{"prayer": "fajr", "tier": "onTime"}');

  -- Upsert is how the client writes: a second write of the same log replaces it.
  insert into public.journey_logs (user_id, log_id, data)
  values (v_owner, v_log, '{"prayer": "fajr", "tier": "qada"}')
  on conflict (user_id, log_id) do update set data = excluded.data;
  if (select data->>'tier' from public.journey_logs where log_id = v_log) <> 'qada' then
    raise exception 'upsert did not replace the log';
  end if;

  update public.journey_state set profile = '{"totalXP": 560}' where user_id = v_owner;
  if (select (profile->>'totalXP')::int from public.journey_state) <> 560 then
    raise exception 'the owner could not update their state';
  end if;

  -- A client cannot pick its own updated_at.
  begin
    update public.journey_logs set updated_at = '2099-01-01' where log_id = v_log;
    raise exception 'a client set updated_at';
  exception when insufficient_privilege then null;
  end;

  -- ...or write somebody else's backup.
  begin
    insert into public.journey_logs (user_id, log_id, data)
    values ('00000000-0000-0000-0000-000000003402', gen_random_uuid(), '{}');
    raise exception 'wrote a log for another user';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

-- Another signed-in person sees nothing and can change nothing.
set local role authenticated;
do $$
declare
  v_friend uuid := '00000000-0000-0000-0000-000000003402';
begin
  perform set_config('request.jwt.claims',
    format('{"sub":"%s","role":"authenticated"}', v_friend), true);
  if (select count(*) from public.journey_state) <> 0
     or (select count(*) from public.journey_logs) <> 0 then
    raise exception 'another user could read the backup';
  end if;
  update public.journey_state set profile = '{}';
  delete from public.journey_logs;
end $$;
reset role;

do $$
begin
  if (select (profile->>'totalXP')::int from public.journey_state) <> 560
     or (select count(*) from public.journey_logs) <> 1 then
    raise exception 'another user changed the backup';
  end if;
end $$;

-- Anon holds nothing at all.
set local role anon;
do $$
begin
  begin
    perform 1 from public.journey_logs;
    raise exception 'anon read journey_logs';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

-- A runaway payload is refused.
do $$
begin
  begin
    insert into public.journey_logs (user_id, log_id, data)
    values ('00000000-0000-0000-0000-000000003401', gen_random_uuid(),
            jsonb_build_object('junk', repeat(md5(random()::text), 400)));
    raise exception 'accepted an oversized log';
  exception when check_violation then null;
  end;
end $$;

-- Deleting the account deletes the backup.
set local role authenticated;
do $$
begin
  perform set_config('request.jwt.claims',
    '{"sub":"00000000-0000-0000-0000-000000003401","role":"authenticated"}', true);
  perform public.delete_account();
end $$;
reset role;

do $$
begin
  if exists (select 1 from public.journey_state)
     or exists (select 1 from public.journey_logs) then
    raise exception 'delete_account left the backup behind';
  end if;
end $$;

rollback;
