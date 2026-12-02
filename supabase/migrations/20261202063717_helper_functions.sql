-- Internal helpers. All live in the private schema, which the API does not expose.

create or replace function private.setting(p_key text) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select s.value from private.settings s where s.key = p_key
$$;

-- The caller's team role, only if they are an active member signed in with two-step verification.
create or replace function private.team_role() returns text
language sql stable security definer
set search_path = ''
as $$
  select tm.role
  from public.team_members tm
  where tm.user_id = (select auth.uid())
    and tm.active
    and coalesce((select auth.jwt() ->> 'aal'), '') = 'aal2'
$$;

create or replace function private.is_team_member() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select private.team_role() is not null
$$;

create or replace function private.role_rank(p_role text) returns integer
language sql immutable
set search_path = ''
as $$
  select case p_role when 'moderator' then 1 when 'editor' then 2 when 'admin' then 3 else 0 end
$$;

-- Raises unless the caller holds at least p_min_role. Returns the caller's user id.
create or replace function private.require_role(p_min_role text) returns uuid
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_role text := private.team_role();
begin
  if v_role is null then
    raise exception 'Sign in with two-step verification as an active team member'
      using errcode = '42501';
  end if;
  if private.role_rank(v_role) < private.role_rank(p_min_role) then
    raise exception 'This action needs the % role', p_min_role using errcode = '42501';
  end if;
  return (select auth.uid());
end $$;

create or replace function private.require_reason(p_reason text) returns text
language plpgsql immutable
set search_path = ''
as $$
begin
  if p_reason is null or char_length(btrim(p_reason)) < 3 then
    raise exception 'A reason is required' using errcode = '22023';
  end if;
  return btrim(p_reason);
end $$;

-- Team members can't act on questions they suggested or backed from any device they
-- have signed in from, or in a race where they declared a link to a candidate or party.
create or replace function private.assert_no_conflict(p_actor uuid, p_question_id bigint) returns void
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_q record;
begin
  select q.race_id, q.submitter_device_hash into v_q
  from public.questions q where q.id = p_question_id;
  if not found then
    raise exception 'Question not found' using errcode = 'P0002';
  end if;

  if exists (select 1 from public.team_conflicts c
             where c.user_id = p_actor and c.race_id = v_q.race_id) then
    raise exception 'You declared a link in this race, so you can''t act on its questions'
      using errcode = '42501';
  end if;

  if v_q.submitter_device_hash is not null and exists (
       select 1 from public.team_devices d
       where d.user_id = p_actor and d.device_hash = v_q.submitter_device_hash) then
    raise exception 'You suggested this question, so someone else must act on it'
      using errcode = '42501';
  end if;

  if exists (select 1
             from public.team_devices d
             join public.backings b on b.device_hash = d.device_hash
             where d.user_id = p_actor and b.question_id = p_question_id) then
    raise exception 'You added your name to this question, so someone else must act on it'
      using errcode = '42501';
  end if;
end $$;

create or replace function private.lagos_today() returns date
language sql stable
set search_path = ''
as $$
  select (now() at time zone 'Africa/Lagos')::date
$$;

-- Today's salt, created on first use if the daily job hasn't run yet.
create or replace function private.current_salt() returns bytea
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_day date := private.lagos_today();
  v_salt bytea;
begin
  select s.salt into v_salt from private.network_salts s where s.day = v_day;
  if v_salt is null then
    insert into private.network_salts (day, salt)
    values (v_day, extensions.gen_random_bytes(32))
    on conflict (day) do nothing;
    select s.salt into v_salt from private.network_salts s where s.day = v_day;
  end if;
  return v_salt;
end $$;

-- Cuts an address to its network (/24 for IPv4, /48 for IPv6) and hashes it with
-- today's salt. The address itself is never stored.
create or replace function private.network_hash(p_ip inet) returns bytea
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_bits integer;
  v_prefix text;
begin
  if p_ip is null then
    raise exception 'Missing network address' using errcode = '22023';
  end if;
  v_bits := case when family(p_ip) = 4 then 24 else 48 end;
  v_prefix := host(network(set_masklen(p_ip, v_bits))) || '/' || v_bits;
  return extensions.hmac(convert_to(v_prefix, 'UTF8'), private.current_salt(), 'sha256');
end $$;

-- The app server sends the device token's SHA-256 as 64 hex characters.
create or replace function private.device_hash(p_hex text) returns bytea
language plpgsql immutable
set search_path = ''
as $$
begin
  if p_hex is null or p_hex !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid device token' using errcode = '22023';
  end if;
  return decode(p_hex, 'hex');
end $$;

-- Active questions a device has backed in a race, oldest first.
create or replace function private.device_backings(p_device bytea, p_race_id bigint) returns bigint[]
language sql stable security definer
set search_path = ''
as $$
  select coalesce(array_agg(b.question_id order by b.created_at), '{}')
  from public.backings b
  join public.questions q on q.id = b.question_id
  where b.device_hash = p_device and b.removed_at is null and q.race_id = p_race_id
$$;

create or replace function private.log_action(
  p_actor uuid, p_question_id bigint, p_action text, p_reason text, p_details jsonb default '{}'
) returns void
language sql security definer
set search_path = ''
as $$
  insert into public.moderation_actions (question_id, actor_id, action, reason, details)
  values (p_question_id, p_actor, p_action, p_reason, coalesce(p_details, '{}'))
$$;

-- Recounts one question's active names right away (used after merges).
create or replace function private.recount(p_question_id bigint) returns integer
language sql security definer
set search_path = ''
as $$
  update public.questions q
  set backing_count = (select count(*) from public.backings b
                       where b.question_id = p_question_id and b.removed_at is null),
      count_updated_at = now()
  where q.id = p_question_id
  returning q.backing_count
$$;

create or replace function private.refresh_state_counts_for(p_ids bigint[]) returns void
language sql security definer
set search_path = ''
as $$
  delete from public.question_state_counts where question_id = any (p_ids);
  insert into public.question_state_counts (question_id, state_code, backing_count)
  select b.question_id, b.state_code, count(*)
  from public.backings b
  where b.question_id = any (p_ids) and b.removed_at is null and b.state_code is not null
  group by b.question_id, b.state_code;
$$;
