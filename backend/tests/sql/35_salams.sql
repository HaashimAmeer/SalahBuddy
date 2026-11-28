-- 35. "Say salam" (20261127000400): once per pair, circle-mates only, private
-- to the two people, gone with delete_account().
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-000000003501', 'host@example.test'),
  ('00000000-0000-0000-0000-000000003502', 'newbie@example.test'),
  ('00000000-0000-0000-0000-000000003503', 'outsider@example.test');

set local role authenticated;
do $$
declare
  v_host   uuid := '00000000-0000-0000-0000-000000003501';
  v_newbie uuid := '00000000-0000-0000-0000-000000003502';
  v_out    uuid := '00000000-0000-0000-0000-000000003503';
  v_code   text;
begin
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_host), true);
  select code into v_code from public.create_circle('Salam', '🌙');

  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_newbie), true);
  perform public.join_circle(v_code);

  -- The host says salam: recorded once, the second is a quiet false.
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_host), true);
  if public.record_salam(v_newbie) is not true then raise exception 'first salam not recorded'; end if;
  if public.record_salam(v_newbie) is not false then raise exception 'second salam recorded twice'; end if;

  begin
    perform public.record_salam(v_host);
    raise exception 'greeted self';
  exception when sqlstate 'SB400' then null;
  end;
  begin
    perform public.record_salam(v_out);
    raise exception 'greeted someone outside the circle';
  exception when sqlstate 'SB403' then null;
  end;
  begin
    insert into public.salams (sender_id, recipient_id, circle_id)
    values (v_host, v_newbie, (select circle_id from public.circle_members where user_id = v_host));
    raise exception 'wrote salams directly';
  exception when insufficient_privilege then null;
  end;

  -- The recipient sees it; an outsider sees nothing.
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_newbie), true);
  if (select count(*) from public.salams) <> 1 then raise exception 'recipient cannot see the salam'; end if;
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_out), true);
  if (select count(*) from public.salams) <> 0 then raise exception 'outsider saw a salam'; end if;

  -- Deleting the account takes the salams with it.
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_newbie), true);
  perform public.delete_account();
end $$;
reset role;

do $$
begin
  if exists (select 1 from public.salams) then raise exception 'delete_account left salams behind'; end if;
end $$;

rollback;
