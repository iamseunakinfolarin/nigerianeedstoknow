-- Assertion and role-switching helpers for the database tests.
create schema if not exists tests;
grant usage on schema tests to anon, authenticated, service_role;

create or replace function tests.ok(p_cond boolean, p_msg text) returns void
language plpgsql as $$
begin
  if p_cond is distinct from true then
    raise exception 'assertion failed: %', p_msg;
  end if;
end $$;

create or replace function tests.eq(p_got anyelement, p_want anyelement, p_msg text) returns void
language plpgsql as $$
begin
  if p_got is distinct from p_want then
    raise exception 'assertion failed: % (got %, want %)', p_msg, p_got, p_want;
  end if;
end $$;

-- Runs p_sql and checks it fails with the given SQLSTATE (or any error when null).
create or replace function tests.raises(p_sql text, p_sqlstate text, p_msg text) returns void
language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if p_sqlstate is null or sqlstate = p_sqlstate then
      return;
    end if;
    raise exception 'assertion failed: % (raised % "%", wanted %)', p_msg, sqlstate, sqlerrm, p_sqlstate;
  end;
  raise exception 'assertion failed: % (no error raised)', p_msg;
end $$;

-- A device token hash as the app server would send it (64 hex characters).
create or replace function tests.dev(p_n int) returns text
language sql immutable as $$
  select encode(extensions.digest('test-device-' || p_n, 'sha256'), 'hex')
$$;

-- Act as a signed-in user for the rest of the transaction.
create or replace function tests.as_user(p_uid uuid, p_aal text default 'aal2') returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', p_uid, 'aal', p_aal, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $$;

create or replace function tests.as_anon() returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  execute 'set local role anon';
end $$;

create or replace function tests.as_service() returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  execute 'set local role service_role';
end $$;

-- Fixtures (run as postgres).
create or replace function tests.make_race(p_status text default 'open', p_state text default 'KW')
returns bigint
language sql as $$
  insert into public.races (type, state_code, election_date, handover_at, status)
  values ('governorship', p_state, date '2027-02-06', now() + interval '30 days', p_status)
  returning id
$$;

create or replace function tests.as_postgres() returns void
language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
end $$;

create or replace function tests.make_question(p_race bigint, p_text text, p_status text default 'published')
returns bigint
language sql as $$
  insert into public.questions (race_id, text, original_text, status, published_at)
  values (p_race, p_text, p_text, p_status, case when p_status = 'published' then now() end)
  returning id
$$;

create or replace function tests.make_member(p_role text, p_name text default null) returns uuid
language plpgsql as $$
declare v_id uuid := gen_random_uuid();
begin
  insert into auth.users (id, email) values (v_id, v_id || '@example.test');
  insert into public.team_members (user_id, display_name, role)
  values (v_id, coalesce(p_name, p_role || ' ' || left(v_id::text, 4)), p_role);
  return v_id;
end $$;

grant execute on all functions in schema tests to anon, authenticated, service_role;
