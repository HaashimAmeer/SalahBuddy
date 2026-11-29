-- 39. live-start's own token (20261129000100): made once, checked exactly,
--     and out of reach of every API role.
\set ON_ERROR_STOP on
begin;

do $$
begin
  if (select count(*) from internal.live_start_token) <> 1 then
    raise exception 'expected exactly one live-start token';
  end if;
  if (select length(token) from internal.live_start_token) < 64 then
    raise exception 'the token is too short';
  end if;
end $$;

-- service_role: the right token passes; wrong, empty and null do not.
create temp table tok on commit drop as select token from internal.live_start_token;
grant select on tok to service_role;
set local role service_role;
do $$
declare v_token text := (select token from tok);
begin
  if not public.live_start_token_ok(v_token) then
    raise exception 'the real token was refused';
  end if;
  if public.live_start_token_ok(v_token || 'x') then raise exception 'a wrong token passed'; end if;
  if public.live_start_token_ok('') then raise exception 'an empty token passed'; end if;
  if public.live_start_token_ok(null) then raise exception 'a null token passed'; end if;
end $$;
reset role;

-- A signed-in user can neither read the token nor ask the question.
set local role authenticated;
do $$
begin
  begin
    perform token from internal.live_start_token;
    raise exception 'authenticated could read the token';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.live_start_token_ok('anything');
    raise exception 'authenticated could call live_start_token_ok';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

set local role anon;
do $$
begin
  begin
    perform public.live_start_token_ok('anything');
    raise exception 'anon could call live_start_token_ok';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

rollback;
