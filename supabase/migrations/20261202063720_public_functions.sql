-- Functions the app server calls. Adding names and suggesting questions are callable
-- only with the server's secret key (service_role), after the server has checked
-- Turnstile. Each returns { ok, reason?, ... } so the page can explain what happened.

-- Add this device's name to a question.
create or replace function public.add_backing(
  p_question_id bigint,
  p_device text,               -- SHA-256 of the device token, hex
  p_ip inet,                   -- cut to a network prefix and hashed; never stored
  p_state_code text default null
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_device bytea := private.device_hash(p_device);
  v_q record;
  v_backed bigint[];
  v_network bytea;
  v_recent integer;
begin
  select q.id, q.race_id, q.status, q.frozen_at, q.backing_count,
         r.status as race_status, r.handover_at
    into v_q
  from public.questions q
  join public.races r on r.id = q.race_id
  where q.id = p_question_id;

  if not found or v_q.status <> 'published' then
    return jsonb_build_object('ok', false, 'reason', 'not_open');
  end if;
  if v_q.race_status <> 'open' or now() >= v_q.handover_at then
    return jsonb_build_object('ok', false, 'reason', 'closed');
  end if;
  if v_q.frozen_at is not null then
    return jsonb_build_object('ok', false, 'reason', 'frozen');
  end if;

  -- One request at a time per device, so two quick taps can't both get through.
  perform pg_advisory_xact_lock(hashtextextended(p_device, 42));

  v_backed := private.device_backings(v_device, v_q.race_id);
  if p_question_id = any (v_backed) then
    return jsonb_build_object('ok', false, 'reason', 'already', 'backed', to_jsonb(v_backed));
  end if;
  if cardinality(v_backed) >= private.setting('names_per_race') then
    return jsonb_build_object('ok', false, 'reason', 'limit', 'backed', to_jsonb(v_backed));
  end if;

  v_network := private.network_hash(p_ip);
  select count(*) into v_recent
  from public.backings b
  where b.network_hash = v_network and b.created_at > now() - interval '1 minute';
  if v_recent >= private.setting('network_names_per_minute_block') then
    return jsonb_build_object('ok', false, 'reason', 'busy');
  end if;

  insert into public.backings (question_id, device_hash, network_hash, state_code)
  values (p_question_id, v_device, v_network,
          (select s.code from public.states s where s.code = upper(btrim(p_state_code))));

  return jsonb_build_object(
    'ok', true,
    'count', v_q.backing_count + 1,   -- the stored count catches up within seconds
    'backed', to_jsonb(v_backed || p_question_id));
end $$;

-- Remove this device's name from a question (allowed until handover, and not while frozen).
create or replace function public.remove_backing(p_question_id bigint, p_device text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_device bytea := private.device_hash(p_device);
  v_q record;
  v_removed integer;
begin
  select q.race_id, q.frozen_at, r.status as race_status, r.handover_at
    into v_q
  from public.questions q
  join public.races r on r.id = q.race_id
  where q.id = p_question_id;

  if not found then
    return jsonb_build_object('ok', false, 'reason', 'not_found');
  end if;
  if v_q.race_status <> 'open' or now() >= v_q.handover_at then
    return jsonb_build_object('ok', false, 'reason', 'closed');
  end if;
  if v_q.frozen_at is not null then
    return jsonb_build_object('ok', false, 'reason', 'frozen');
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_device, 42));

  update public.backings b
  set removed_at = now(), removed_reason = 'by_device'
  where b.question_id = p_question_id and b.device_hash = v_device and b.removed_at is null;
  get diagnostics v_removed = row_count;

  return jsonb_build_object(
    'ok', v_removed > 0,
    'reason', case when v_removed = 0 then 'not_backed' end,
    'backed', to_jsonb(private.device_backings(v_device, v_q.race_id)));
end $$;

-- Which questions this device has backed in a race (to show "You're asking this").
create or replace function public.my_backings(p_device text, p_race_id bigint) returns bigint[]
language sql stable security definer
set search_path = ''
as $$
  select private.device_backings(private.device_hash(p_device), p_race_id)
$$;

-- Suggest a question. It goes to the review queue and isn't public until approved.
create or replace function public.submit_question(
  p_race_id bigint,
  p_text text,
  p_language text,
  p_device text,
  p_ip inet
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_device bytea := private.device_hash(p_device);
  v_text text := regexp_replace(btrim(coalesce(p_text, '')), '\s+', ' ', 'g');
  v_lower text;
  v_language text := case when p_language in ('en', 'pcm') then p_language else 'en' end;
  v_race record;
  v_network bytea;
  v_flags text[] := '{}';
  v_id bigint;
begin
  select r.status, r.handover_at into v_race from public.races r where r.id = p_race_id;
  if not found or v_race.status <> 'open' or now() >= v_race.handover_at then
    return jsonb_build_object('ok', false, 'reason', 'closed');
  end if;
  if char_length(v_text) < 10 then
    return jsonb_build_object('ok', false, 'reason', 'too_short');
  end if;
  if char_length(v_text) > 200 then
    return jsonb_build_object('ok', false, 'reason', 'too_long');
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_device, 43));

  if (select count(*) from public.questions q
      where q.submitter_device_hash = v_device
        and q.created_at > now() - interval '1 day')
     >= private.setting('device_submissions_per_day') then
    return jsonb_build_object('ok', false, 'reason', 'device_limit');
  end if;

  v_network := private.network_hash(p_ip);
  if (select count(*) from public.questions q
      where q.submitter_network_hash = v_network
        and q.created_at > now() - interval '1 hour')
     >= private.setting('network_submissions_per_hour') then
    return jsonb_build_object('ok', false, 'reason', 'busy');
  end if;

  -- Hints for moderators. A person makes every decision.
  v_lower := lower(v_text);
  if v_text ~ '(\+?234|\m0)[789][01][0-9]{8}' then
    v_flags := array_append(v_flags, 'phone_number');
  end if;
  if v_text ~* '[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}' then
    v_flags := array_append(v_flags, 'email');
  end if;
  if v_text ~* '(https?://|www\.)' then
    v_flags := array_append(v_flags, 'link');
  end if;
  v_flags := v_flags || coalesce((
    select array_agg(distinct t.kind order by t.kind)
    from private.flag_terms t
    where v_lower ~ ('\m' || t.term || '\M')), '{}');
  if exists (
    select 1 from public.questions q
    where q.race_id = p_race_id
      and q.status in ('in_review', 'published')
      and q.text operator(extensions.%) v_text
      and extensions.similarity(q.text, v_text) >= private.setting('duplicate_similarity')) then
    v_flags := array_append(v_flags, 'possible_duplicate');
  end if;

  insert into public.questions (
    race_id, text, original_text, language, flags,
    submitter_device_hash, submitter_network_hash)
  values (p_race_id, v_text, v_text, v_language, v_flags, v_device, v_network)
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id, 'status', 'in_review');
end $$;

-- What happened to the questions this device suggested, including the rule broken
-- when one was declined. Declined text is never public.
create or replace function public.my_submissions(p_device text) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', q.id,
           'text', q.text,
           'status', q.status,
           'decline_rule', q.decline_rule,
           'decline_note', q.decline_note,
           'merged_into_id', q.merged_into_id,
           'created_at', q.created_at,
           'published_at', q.published_at)
         order by q.created_at desc), '[]')
  from (
    select * from public.questions q
    where q.submitter_device_hash = private.device_hash(p_device)
    order by q.created_at desc
    limit 20
  ) q
$$;

-- Published questions similar to what someone is typing. Runs with the caller's
-- rights, so it can only ever return public rows. The opening words most questions
-- share ("How will you", "Wetin you go do") are ignored, so matches are about the topic.
create or replace function public.similar_questions(
  p_race_id bigint,
  p_query text,
  p_limit integer default 5
) returns table (id bigint, text text, backing_count integer, score real)
language sql stable security invoker
set search_path = ''
set pg_trgm.word_similarity_threshold = 0.3
as $$
  with input as (
    select btrim(regexp_replace(
             lower(btrim(coalesce(p_query, ''))),
             '^(how (will|would|can|do) you|what (will|would) you do( to| about)?|what is your plan( for| to)?'
               '|wetin you go do( about| make)?|wetin be your plan( for)?|how you go( take)?|will you)( |$)',
             '')) as q
  )
  select qn.id, qn.text, qn.backing_count, extensions.word_similarity(input.q, qn.text) as score
  from public.questions qn, input
  where qn.race_id = p_race_id
    and qn.status = 'published'
    and qn.demoted_at is null
    and char_length(input.q) >= 4
    and input.q operator(extensions.<%) qn.text
  order by score desc, qn.backing_count desc
  limit least(greatest(coalesce(p_limit, 5), 1), 20)
$$;
