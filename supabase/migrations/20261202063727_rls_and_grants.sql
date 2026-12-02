-- Row-level security and privileges.
--
-- Supabase exposes new public tables and functions to the API roles by default. This
-- migration takes everything away from anon and authenticated, then grants back only
-- what each role needs:
--   anon (the public site)   : read public rows and safe columns; similar_questions.
--   authenticated (the team) : read for active members signed in with two-step
--                              verification; moderation through functions only.
--   service_role (the server): the add-name and ask functions.
-- No table accepts writes from the API. Every write goes through a function.

revoke all on all tables in schema public from public, anon, authenticated;
revoke all on all sequences in schema public from public, anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;
revoke all on all tables in schema private from public, anon, authenticated, service_role;
revoke all on all functions in schema private from public, anon, authenticated, service_role;

-- New objects stay private until a migration grants access. Postgres lets everyone
-- execute new functions by default, and that can only be turned off globally.
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;
alter default privileges in schema public revoke execute on functions from anon, authenticated;
alter default privileges revoke execute on functions from public;

alter table public.states enable row level security;
alter table public.races enable row level security;
alter table public.candidates enable row level security;
alter table public.questions enable row level security;
alter table public.backings enable row level security;
alter table public.question_state_counts enable row level security;
alter table public.team_members enable row level security;
alter table public.team_conflicts enable row level security;
alter table public.team_devices enable row level security;
alter table public.moderation_actions enable row level security;
alter table public.integrity_notes enable row level security;
alter table public.integrity_alerts enable row level security;

-- RLS helper used by team policies.
grant usage on schema private to authenticated;
grant execute on function private.is_team_member() to authenticated;

-- States, races, candidates: public reference data.
grant select on public.states, public.races, public.candidates to anon, authenticated;

create policy "Anyone can read states"
  on public.states for select to anon, authenticated
  using (true);

create policy "Anyone can read races that are not drafts"
  on public.races for select to anon
  using (status <> 'draft');

create policy "Team can read all races; others see non-drafts"
  on public.races for select to authenticated
  using (status <> 'draft' or (select private.is_team_member()));

create policy "Anyone can read candidates"
  on public.candidates for select to anon, authenticated
  using (true);

-- Questions: the public sees published questions (and merged ones that were public,
-- so old links can redirect) and only the safe columns. Hashes, flags, original text
-- and decline details are never public.
grant select (id, race_id, text, language, status, merged_into_id, demoted_at, demote_reason,
              frozen_at, backing_count, count_updated_at, published_at, created_at)
  on public.questions to anon;
grant select on public.questions to authenticated;

create policy "Anyone can read public questions"
  on public.questions for select to anon
  using (status in ('published', 'selected', 'sent')
         or (status = 'merged' and published_at is not null));

create policy "Team can read all questions"
  on public.questions for select to authenticated
  using ((select private.is_team_member()));

-- Per-state breakdown and integrity notes follow the visibility of their question.
grant select on public.question_state_counts to anon, authenticated;

create policy "State counts follow question visibility"
  on public.question_state_counts for select to anon, authenticated
  using (exists (select 1 from public.questions q where q.id = question_id));

grant select (id, question_id, body, created_at) on public.integrity_notes to anon;
grant select on public.integrity_notes to authenticated;

create policy "Integrity notes follow question visibility"
  on public.integrity_notes for select to anon, authenticated
  using (exists (select 1 from public.questions q where q.id = question_id));

-- Team-only reads.
grant select on public.team_members, public.team_conflicts, public.moderation_actions,
                public.integrity_alerts to authenticated;

create policy "Team can read the team"
  on public.team_members for select to authenticated
  using ((select private.is_team_member()));

create policy "Team can read declared conflicts"
  on public.team_conflicts for select to authenticated
  using ((select private.is_team_member()));

create policy "Team can read the action log"
  on public.moderation_actions for select to authenticated
  using ((select private.is_team_member()));

create policy "Team can read integrity alerts"
  on public.integrity_alerts for select to authenticated
  using ((select private.is_team_member()));

-- backings and team_devices: RLS on, no grants, no policies. Nobody reads individual
-- name records through the API, the team included; the integrity view uses totals.

-- Functions.
grant execute on function public.similar_questions(bigint, text, integer)
  to anon, authenticated, service_role;

grant execute on function public.add_backing(bigint, text, inet, text) to service_role;
grant execute on function public.remove_backing(bigint, text) to service_role;
grant execute on function public.my_backings(text, bigint) to service_role;
grant execute on function public.submit_question(bigint, text, text, text, inet) to service_role;
grant execute on function public.my_submissions(text) to service_role;

grant execute on function public.mod_approve(bigint, text, text) to authenticated;
grant execute on function public.mod_decline(bigint, text, text) to authenticated;
grant execute on function public.mod_merge(bigint, bigint, text) to authenticated;
grant execute on function public.mod_demote(bigint, text) to authenticated;
grant execute on function public.mod_undemote(bigint, text) to authenticated;
grant execute on function public.mod_freeze(bigint, text) to authenticated;
grant execute on function public.mod_unfreeze(bigint, text) to authenticated;
grant execute on function public.mod_add_note(bigint, text) to authenticated;
grant execute on function public.mod_acknowledge_alert(bigint, text) to authenticated;
grant execute on function public.team_register_device(text) to authenticated;
grant execute on function public.team_declare_conflict(bigint, text) to authenticated;
grant execute on function public.admin_remove_conflict(uuid, bigint, text) to authenticated;
grant execute on function public.admin_set_member(uuid, text, text, boolean, text) to authenticated;
grant execute on function public.team_question_timeline(bigint, integer, integer) to authenticated;
grant execute on function public.team_question_networks(bigint, integer) to authenticated;
