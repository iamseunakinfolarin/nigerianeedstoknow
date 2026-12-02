-- Core tables: states, races, candidates, questions, names (backings).

create table public.states (
  code text primary key check (code ~ '^[A-Z]{2}$'),  -- ISO 3166-2:NG suffix, e.g. LA, FC
  name text not null unique
);

create table public.races (
  id bigint generated always as identity primary key,
  type text not null check (type in ('presidential', 'governorship')),
  state_code text references public.states (code),
  election_date date not null,
  handover_at timestamptz not null,          -- top questions locked and sent
  answers_due_at timestamptz,
  reveal_at timestamptz,
  blackout_starts_at timestamptz,
  status text not null default 'draft'
    check (status in ('draft', 'open', 'locked', 'revealed', 'closed')),
  created_at timestamptz not null default now(),
  constraint races_state_matches_type check ((type = 'presidential') = (state_code is null)),
  constraint races_one_per_election unique nulls not distinct (type, state_code, election_date)
);
create index races_state_code_idx on public.races (state_code);

create table public.candidates (
  id bigint generated always as identity primary key,
  race_id bigint not null references public.races (id),
  name text not null,
  party text not null,
  running_mate text,
  photo_path text,
  disclosure_note text,
  created_at timestamptz not null default now()
);
create index candidates_race_id_idx on public.candidates (race_id);

create table public.questions (
  id bigint generated always as identity primary key,
  race_id bigint not null references public.races (id),
  text text not null check (char_length(text) between 10 and 200),
  original_text text not null check (char_length(original_text) between 10 and 200),
  language text not null default 'en' check (language in ('en', 'pcm')),  -- pcm: Nigerian Pidgin
  status text not null default 'in_review'
    check (status in ('in_review', 'published', 'declined', 'merged', 'selected', 'sent')),
  decline_rule text check (decline_rule in (
    'not_policy', 'not_for_every_candidate', 'allegation', 'hate_speech',
    'threat', 'personal_info', 'not_a_question')),
  decline_note text,
  merged_into_id bigint references public.questions (id),
  demoted_at timestamptz,
  demote_reason text,                         -- published on the question page
  frozen_at timestamptz,                      -- the public note lives in integrity_notes
  flags text[] not null default '{}',         -- automatic hints for moderators
  backing_count integer not null default 0 check (backing_count >= 0),
  count_updated_at timestamptz,
  submitter_device_hash bytea check (octet_length(submitter_device_hash) = 32),
  submitter_network_hash bytea check (octet_length(submitter_network_hash) = 32),
  created_at timestamptz not null default now(),
  published_at timestamptz,
  updated_at timestamptz not null default now(),
  constraint questions_declined_has_rule check ((status = 'declined') = (decline_rule is not null)),
  constraint questions_merged_has_target check ((status = 'merged') = (merged_into_id is not null)),
  constraint questions_not_merged_into_self check (merged_into_id <> id),
  constraint questions_demotion_has_reason check ((demoted_at is null) = (demote_reason is null))
);
create index questions_race_id_idx on public.questions (race_id);
create index questions_merged_into_id_idx on public.questions (merged_into_id);
-- Ranking on the home page: open questions in a race by number of people asking.
create index questions_ranking_idx on public.questions (race_id, backing_count desc)
  where status = 'published' and demoted_at is null;
-- Review queue.
create index questions_in_review_idx on public.questions (created_at) where status = 'in_review';
-- Per-device and per-network submission limits.
create index questions_submitter_device_idx on public.questions (submitter_device_hash, created_at);
create index questions_submitter_network_idx on public.questions (submitter_network_hash, created_at);
-- Similar questions as you type, and duplicate hints.
create index questions_text_trgm_idx on public.questions using gin (text extensions.gin_trgm_ops);

-- One row per name added. No personal data: hashes only.
create table public.backings (
  id bigint generated always as identity primary key,
  question_id bigint not null references public.questions (id),
  device_hash bytea not null check (octet_length(device_hash) = 32),
  network_hash bytea not null check (octet_length(network_hash) = 32),  -- daily-salted prefix hash
  state_code text references public.states (code),                     -- optional, self-reported
  created_at timestamptz not null default now(),
  removed_at timestamptz,
  removed_reason text check (removed_reason in ('by_device', 'merge_duplicate')),
  constraint backings_removal_has_reason check ((removed_at is null) = (removed_reason is null))
);
-- One active name per device per question. Also serves index-only counting per question.
create unique index backings_one_active_per_device
  on public.backings (question_id, device_hash) where removed_at is null;
-- The 3-questions-per-race limit and "which questions has this device backed".
create index backings_device_active_idx on public.backings (device_hash) where removed_at is null;
-- Integrity view (names over time) and recounts.
create index backings_question_created_idx on public.backings (question_id, created_at);
-- Network rate limits and burst detection.
create index backings_network_created_idx on public.backings (network_hash, created_at);
-- Finding questions whose names changed since the last recount.
create index backings_created_idx on public.backings (created_at);
create index backings_removed_idx on public.backings (removed_at) where removed_at is not null;

-- Where people chose to say, which states the names came from. Refreshed by a job.
create table public.question_state_counts (
  question_id bigint not null references public.questions (id),
  state_code text not null references public.states (code),
  backing_count integer not null check (backing_count > 0),
  primary key (question_id, state_code)
);
create index question_state_counts_state_code_idx on public.question_state_counts (state_code);

create or replace function private.touch_updated_at() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end $$;

-- Only real edits bump updated_at, not the recount job.
create trigger questions_touch_updated_at
  before update of text, status, decline_rule, decline_note, merged_into_id,
                   demoted_at, demote_reason, frozen_at
  on public.questions
  for each row execute function private.touch_updated_at();
