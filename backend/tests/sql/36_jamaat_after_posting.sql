-- 36. "Post now, details later" (2026-11-28): jamaat is answered AFTER the
--     post, as an upsert of the same row. The owner must be able to flip it
--     both ways (friends re-derive XP from it on their next pull), a
--     circle-mate must not be able to touch it, and the edit must not move
--     the retention clock.
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-000000003601', 'poster@example.test'),
  ('00000000-0000-0000-0000-000000003602', 'mate@example.test');

set local role authenticated;

do $$
declare
  v_me     uuid := '00000000-0000-0000-0000-000000003601';
  v_mate   uuid := '00000000-0000-0000-0000-000000003602';
  v_circle uuid;
  v_code   text;
  v_post   uuid := '00000000-0000-0000-0000-0000000036a1';
  v_before timestamptz;
  v_rows   int;
begin
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_me), true);
  select id, code into v_circle, v_code from public.create_circle('Jamaat', '🕌');

  -- The quick post: jamaat not answered yet, so it goes out false.
  insert into public.posts (id, user_id, circle_id, day_key, prayer, tier, logged_at, jamaat)
  values (v_post, v_me, v_circle, '2026-11-28', 'asr', 'lastCall', now(), false);
  select created_at into v_before from public.posts where id = v_post;

  -- After prayer: "Yes".
  update public.posts set jamaat = true where id = v_post;
  if not (select jamaat from public.posts where id = v_post) then
    raise exception 'the owner could not answer jamaat after posting';
  end if;
  -- ...and changed their mind.
  update public.posts set jamaat = false where id = v_post;
  if (select jamaat from public.posts where id = v_post) then
    raise exception 'the owner could not take a jamaat answer back';
  end if;
  if (select created_at from public.posts where id = v_post) <> v_before then
    raise exception 'answering jamaat moved the retention clock';
  end if;

  -- A circle-mate sees the post but cannot answer for its owner.
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_mate), true);
  perform public.join_circle(v_code);
  if not exists (select 1 from public.posts where id = v_post) then
    raise exception 'a circle-mate cannot see the post at all (fixture broken)';
  end if;
  update public.posts set jamaat = true where id = v_post;
  get diagnostics v_rows = row_count;
  if v_rows <> 0 then
    raise exception 'a circle-mate changed somebody else''s jamaat';
  end if;
end $$;

rollback;
