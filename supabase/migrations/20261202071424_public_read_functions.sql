-- Page-level reads: each public page loads everything it needs in one call.
-- All run with the caller's rights (security invoker), so row-level security and the
-- column grants decide what comes back. They only select public columns.

-- Home page: the race, its ranked questions, and the demoted ones with their reasons.
create or replace function public.board(p_race_id bigint default null, p_limit integer default 50)
returns jsonb
language sql stable security invoker
set search_path = ''
as $$
  with race as (
    select r.id, r.type, r.state_code, r.election_date, r.handover_at, r.status
    from public.races r
    where (p_race_id is null and r.type = 'presidential') or r.id = p_race_id
    order by r.election_date desc
    limit 1
  ), ranked as (
    select q.id, q.text, q.language, q.status, q.backing_count,
           q.frozen_at is not null as frozen, q.published_at
    from public.questions q
    join race on race.id = q.race_id
    where q.status in ('published', 'selected', 'sent') and q.demoted_at is null
    order by q.backing_count desc, q.published_at, q.id
    limit least(greatest(coalesce(p_limit, 50), 1), 200)
  ), demoted as (
    select q.id, q.text, q.demote_reason
    from public.questions q
    join race on race.id = q.race_id
    where q.status = 'published' and q.demoted_at is not null
    order by q.demoted_at desc
    limit 20
  )
  select jsonb_build_object(
    'race', (select to_jsonb(race) from race),
    'questions', coalesce((select jsonb_agg(to_jsonb(ranked)
                                            order by ranked.backing_count desc, ranked.published_at, ranked.id)
                           from ranked), '[]'::jsonb),
    'published_count', (select count(*) from public.questions q join race on race.id = q.race_id
                        where q.status in ('published', 'selected', 'sent')),
    'demoted', coalesce((select jsonb_agg(to_jsonb(demoted)) from demoted), '[]'::jsonb))
  where exists (select 1 from race)
$$;

-- Question page: the question, its race, its rank, the states names came from, and
-- integrity notes. Returns null for questions the caller can't see.
create or replace function public.question_page(p_id bigint)
returns jsonb
language sql stable security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'question', jsonb_build_object(
      'id', q.id,
      'race_id', q.race_id,
      'text', q.text,
      'language', q.language,
      'status', q.status,
      'backing_count', q.backing_count,
      'count_updated_at', q.count_updated_at,
      'published_at', q.published_at,
      'frozen', q.frozen_at is not null,
      'demoted', q.demoted_at is not null,
      'demote_reason', q.demote_reason,
      'merged_into_id', q.merged_into_id),
    'race', (select jsonb_build_object('id', r.id, 'type', r.type, 'state_code', r.state_code,
                                       'election_date', r.election_date,
                                       'handover_at', r.handover_at, 'status', r.status)
             from public.races r where r.id = q.race_id),
    'rank', case when q.demoted_at is null and q.status in ('published', 'selected', 'sent') then
              (select count(*) + 1 from public.questions o
               where o.race_id = q.race_id
                 and o.status in ('published', 'selected', 'sent')
                 and o.demoted_at is null
                 and o.backing_count > q.backing_count)
            end,
    'states', coalesce((select jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name,
                                                            'count', c.backing_count)
                                         order by c.backing_count desc, s.name)
                        from public.question_state_counts c
                        join public.states s on s.code = c.state_code
                        where c.question_id = q.id), '[]'::jsonb),
    'notes', coalesce((select jsonb_agg(jsonb_build_object('body', n.body, 'created_at', n.created_at)
                                        order by n.created_at desc)
                       from public.integrity_notes n
                       where n.question_id = q.id), '[]'::jsonb))
  from public.questions q
  where q.id = p_id
$$;

-- Live counts for the top questions in a race (home page refresh).
create or replace function public.live_counts(p_race_id bigint, p_limit integer default 50)
returns jsonb
language sql stable security invoker
set search_path = ''
as $$
  with top as (
    select q.id, q.backing_count, q.count_updated_at, q.frozen_at is not null as frozen
    from public.questions q
    where q.race_id = p_race_id
      and q.status in ('published', 'selected', 'sent')
      and q.demoted_at is null
    order by q.backing_count desc, q.published_at, q.id
    limit least(greatest(coalesce(p_limit, 50), 1), 200)
  )
  select jsonb_build_object(
    'counts', coalesce(jsonb_object_agg(top.id, top.backing_count), '{}'::jsonb),
    'frozen', coalesce(jsonb_agg(top.id) filter (where top.frozen), '[]'::jsonb),
    'updated_at', max(top.count_updated_at))
  from top
$$;

-- Live count for one question (question page refresh).
create or replace function public.question_count(p_id bigint)
returns jsonb
language sql stable security invoker
set search_path = ''
as $$
  select jsonb_build_object('id', q.id, 'count', q.backing_count, 'status', q.status,
                            'frozen', q.frozen_at is not null, 'updated_at', q.count_updated_at)
  from public.questions q
  where q.id = p_id
$$;

revoke all on function public.board(bigint, integer) from public;
revoke all on function public.question_page(bigint) from public;
revoke all on function public.live_counts(bigint, integer) from public;
revoke all on function public.question_count(bigint) from public;
grant execute on function public.board(bigint, integer) to anon, authenticated, service_role;
grant execute on function public.question_page(bigint) to anon, authenticated, service_role;
grant execute on function public.live_counts(bigint, integer) to anon, authenticated, service_role;
grant execute on function public.question_count(bigint) to anon, authenticated, service_role;
