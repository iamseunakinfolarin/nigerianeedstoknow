-- Candidate profiles, all election levels, and questions aimed at one candidate.

-- Levels, in the order rows appear: by the power the office holds.
alter table public.races drop constraint races_type_check;
alter table public.races add constraint races_type_check check (type in (
  'presidential', 'senate', 'house_of_reps', 'governorship', 'state_assembly', 'lga_chair'));
alter table public.races drop constraint races_state_matches_type;
alter table public.races add constraint races_state_matches_type
  check ((type = 'presidential') = (state_code is null));
-- Senatorial district, federal or state constituency, or local government area.
alter table public.races add column district text;
alter table public.races drop constraint races_one_per_election;
alter table public.races add constraint races_one_per_election
  unique nulls not distinct (type, state_code, district, election_date);

create or replace function public.level_rank(p_type text) returns integer
language sql immutable set search_path = '' as $$
  select case p_type when 'presidential' then 1 when 'senate' then 2 when 'house_of_reps' then 3
    when 'governorship' then 4 when 'state_assembly' then 5 when 'lga_chair' then 6 else 9 end
$$;

alter table public.candidates
  add column is_incumbent boolean not null default false,
  add column ballot_order integer,
  add column bio text,
  add column bio_source_url text,
  add column photo_url text,
  add column photo_credit text;

-- Promises a candidate made, each with its source. Shown with the date and link.
create table public.promises (
  id bigint generated always as identity primary key,
  candidate_id bigint not null references public.candidates (id),
  promise text not null check (char_length(btrim(promise)) between 5 and 300),
  made_on date,
  source_url text not null,
  source_name text not null,
  created_at timestamptz not null default now()
);
create index promises_candidate_id_idx on public.promises (candidate_id);
alter table public.promises enable row level security;
revoke all on public.promises from anon, authenticated;
grant select on public.promises to anon, authenticated;
create policy "Anyone can read promises" on public.promises for select to anon, authenticated using (true);

-- A question can be aimed at one candidate. It is listed below the shared questions.
alter table public.questions
  add column target_candidate_id bigint references public.candidates (id),
  add column topic text check (char_length(topic) <= 30);
create index questions_target_candidate_idx on public.questions (target_candidate_id);
grant select (target_candidate_id, topic) on public.questions to anon;

-- Home page rows: every level with its races and candidates. Incumbents first, then
-- ballot order. Each candidate carries counts of shared and single questions.
create or replace function public.candidate_rows()
returns jsonb
language sql stable security invoker
set search_path = ''
as $$
  select coalesce(jsonb_agg(lvl order by public.level_rank(lvl->>'type')), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'type', r.type,
      'races', jsonb_agg(jsonb_build_object(
        'id', r.id, 'state_code', r.state_code, 'district', r.district,
        'handover_at', r.handover_at, 'status', r.status,
        'candidates', coalesce((
          select jsonb_agg(jsonb_build_object(
                   'id', c.id, 'name', c.name, 'party', c.party, 'running_mate', c.running_mate,
                   'is_incumbent', c.is_incumbent, 'photo_url', c.photo_url,
                   'single_questions', (select count(*) from public.questions q
                                        where q.target_candidate_id = c.id
                                          and q.status in ('published','selected','sent')))
                 order by c.is_incumbent desc, c.ballot_order nulls last, c.name)
          from public.candidates c where c.race_id = r.id), '[]'::jsonb))
        order by r.state_code nulls first, r.district nulls first)) as lvl
    from public.races r
    where r.status <> 'draft'
    group by r.type
  ) levels
$$;

-- Candidate page: profile, promises, shared questions (top 5 in the race) and
-- questions aimed at this candidate.
create or replace function public.candidate_page(p_id bigint)
returns jsonb
language sql stable security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'candidate', jsonb_build_object('id', c.id, 'name', c.name, 'party', c.party,
      'running_mate', c.running_mate, 'is_incumbent', c.is_incumbent, 'bio', c.bio,
      'bio_source_url', c.bio_source_url, 'photo_url', c.photo_url, 'photo_credit', c.photo_credit,
      'disclosure_note', c.disclosure_note),
    'race', (select jsonb_build_object('id', r.id, 'type', r.type, 'state_code', r.state_code,
               'district', r.district, 'handover_at', r.handover_at, 'status', r.status)
             from public.races r where r.id = c.race_id),
    'promises', coalesce((select jsonb_agg(jsonb_build_object('promise', p.promise, 'made_on', p.made_on,
                 'source_url', p.source_url, 'source_name', p.source_name) order by p.made_on desc nulls last)
               from public.promises p where p.candidate_id = c.id), '[]'::jsonb),
    'shared', coalesce((select jsonb_agg(to_jsonb(s) order by s.backing_count desc) from (
                 select q.id, q.text, q.topic, q.status, q.backing_count
                 from public.questions q
                 where q.race_id = c.race_id and q.target_candidate_id is null
                   and q.status in ('published','selected','sent') and q.demoted_at is null
                 order by q.backing_count desc limit 5) s), '[]'::jsonb),
    'single', coalesce((select jsonb_agg(to_jsonb(s) order by s.backing_count desc) from (
                 select q.id, q.text, q.topic, q.status, q.backing_count
                 from public.questions q
                 where q.target_candidate_id = c.id
                   and q.status in ('published','selected','sent') and q.demoted_at is null
                 order by q.backing_count desc limit 20) s), '[]'::jsonb))
  from public.candidates c
  where c.id = p_id
$$;

revoke all on function public.candidate_rows() from public;
revoke all on function public.candidate_page(bigint) from public;
revoke all on function public.level_rank(text) from public;
grant execute on function public.candidate_rows() to anon, authenticated, service_role;
grant execute on function public.candidate_page(bigint) to anon, authenticated, service_role;
grant execute on function public.level_rank(text) to anon, authenticated, service_role;

-- The main ranking lists shared questions only; single-candidate ones live on profiles.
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
      and q.target_candidate_id is null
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

