-- Moderation. Callable by signed-in team members only. Every function checks role,
-- two-step sign-in and conflicts inside the database, and writes its log entry in the
-- same transaction as the change.
--
-- Default role split: moderators work the queue, demote and freeze; editors can also
-- reverse a demotion or freeze and post standalone integrity notes; admins manage the team.

-- When a question is approved, the person who suggested it counts as its first name,
-- if their device still has room in the race.
create or replace function private.add_submitter_name(p_question_id bigint) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_q record;
begin
  select q.race_id, q.submitter_device_hash, q.submitter_network_hash into v_q
  from public.questions q where q.id = p_question_id;
  if v_q.submitter_device_hash is null or v_q.submitter_network_hash is null then
    return;
  end if;
  perform pg_advisory_xact_lock(hashtextextended(encode(v_q.submitter_device_hash, 'hex'), 42));
  if cardinality(private.device_backings(v_q.submitter_device_hash, v_q.race_id))
     >= private.setting('names_per_race') then
    return;
  end if;
  insert into public.backings (question_id, device_hash, network_hash)
  values (p_question_id, v_q.submitter_device_hash, v_q.submitter_network_hash)
  on conflict do nothing;
end $$;

create or replace function public.mod_approve(
  p_question_id bigint,
  p_reason text default 'Meets the rules',
  p_edited_text text default null      -- a typo fix; anything bigger is refused
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('moderator');
  v_reason text := private.require_reason(p_reason);
  v_q public.questions;
  v_text text;
  v_action text := 'approve';
begin
  select * into v_q from public.questions where id = p_question_id for update;
  if not found then
    raise exception 'Question not found' using errcode = 'P0002';
  end if;
  perform private.assert_no_conflict(v_actor, p_question_id);
  if v_q.status <> 'in_review' then
    raise exception 'Only questions in review can be approved' using errcode = '22023';
  end if;

  v_text := v_q.text;
  if p_edited_text is not null then
    v_text := regexp_replace(btrim(p_edited_text), '\s+', ' ', 'g');
    if char_length(v_text) not between 10 and 200 then
      raise exception 'Questions must be 10 to 200 characters' using errcode = '22023';
    end if;
    if extensions.similarity(v_text, v_q.original_text) < private.setting('typo_fix_similarity') then
      raise exception 'That is more than a typo fix. Decline the question instead.'
        using errcode = '22023';
    end if;
    if v_text <> v_q.text then
      v_action := 'approve_with_edit';
    end if;
  end if;

  update public.questions
  set status = 'published', text = v_text, published_at = now()
  where id = p_question_id;

  perform private.log_action(v_actor, p_question_id, v_action, v_reason,
    case when v_action = 'approve_with_edit'
         then jsonb_build_object('before', v_q.text, 'after', v_text)
         else '{}'::jsonb end);
  perform private.add_submitter_name(p_question_id);
  perform private.recount(p_question_id);

  return jsonb_build_object('ok', true, 'status', 'published');
end $$;

create or replace function public.mod_decline(
  p_question_id bigint,
  p_rule text,
  p_note text default null
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('moderator');
  v_q public.questions;
begin
  if p_rule is null or p_rule not in ('not_policy', 'not_for_every_candidate', 'allegation',
      'hate_speech', 'threat', 'personal_info', 'not_a_question') then
    raise exception 'Choose the rule the question breaks' using errcode = '22023';
  end if;
  select * into v_q from public.questions where id = p_question_id for update;
  if not found then
    raise exception 'Question not found' using errcode = 'P0002';
  end if;
  perform private.assert_no_conflict(v_actor, p_question_id);
  if v_q.status <> 'in_review' then
    raise exception 'Only questions in review can be declined' using errcode = '22023';
  end if;

  update public.questions
  set status = 'declined', decline_rule = p_rule, decline_note = nullif(btrim(p_note), '')
  where id = p_question_id;

  perform private.log_action(v_actor, p_question_id, 'decline',
    coalesce(nullif(btrim(p_note), ''), p_rule), jsonb_build_object('rule', p_rule));
  return jsonb_build_object('ok', true, 'status', 'declined');
end $$;

-- Merge a question into an existing published one. All names move to the target;
-- a device that backed both keeps a single name.
create or replace function public.mod_merge(
  p_source_id bigint,
  p_target_id bigint,
  p_reason text
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('moderator');
  v_reason text := private.require_reason(p_reason);
  v_src public.questions;
  v_tgt public.questions;
  v_duplicates integer;
  v_moved integer;
begin
  if p_source_id = p_target_id then
    raise exception 'Choose a different question to merge into' using errcode = '22023';
  end if;

  -- Lock both rows in a fixed order so two merges can't deadlock.
  perform 1 from public.questions
  where id in (p_source_id, p_target_id) order by id for update;

  select * into v_src from public.questions where id = p_source_id;
  select * into v_tgt from public.questions where id = p_target_id;
  if v_src.id is null or v_tgt.id is null then
    raise exception 'Question not found' using errcode = 'P0002';
  end if;
  perform private.assert_no_conflict(v_actor, p_source_id);
  perform private.assert_no_conflict(v_actor, p_target_id);

  if v_src.race_id <> v_tgt.race_id then
    raise exception 'Questions can only be merged within the same race' using errcode = '22023';
  end if;
  if v_src.status not in ('in_review', 'published') then
    raise exception 'Only questions in review or published can be merged' using errcode = '22023';
  end if;
  if v_tgt.status <> 'published' then
    raise exception 'Merge into a published question' using errcode = '22023';
  end if;
  if v_src.frozen_at is not null or v_tgt.frozen_at is not null then
    raise exception 'Unfreeze both questions before merging' using errcode = '22023';
  end if;

  update public.backings b
  set removed_at = now(), removed_reason = 'merge_duplicate'
  where b.question_id = p_source_id and b.removed_at is null
    and exists (select 1 from public.backings t
                where t.question_id = p_target_id
                  and t.device_hash = b.device_hash
                  and t.removed_at is null);
  get diagnostics v_duplicates = row_count;

  update public.backings
  set question_id = p_target_id
  where question_id = p_source_id and removed_at is null;
  get diagnostics v_moved = row_count;

  -- Anything merged into the source now points straight at the target.
  update public.questions set merged_into_id = p_target_id where merged_into_id = p_source_id;
  update public.questions set status = 'merged', merged_into_id = p_target_id where id = p_source_id;

  perform private.recount(p_source_id);
  perform private.recount(p_target_id);
  perform private.refresh_state_counts_for(array[p_source_id, p_target_id]);

  perform private.log_action(v_actor, p_source_id, 'merge', v_reason,
    jsonb_build_object('into', p_target_id, 'names_moved', v_moved,
                       'duplicate_names_removed', v_duplicates));
  return jsonb_build_object('ok', true, 'names_moved', v_moved,
                            'duplicate_names_removed', v_duplicates);
end $$;

-- Drop a published question from the ranking. The reason is shown publicly.
create or replace function public.mod_demote(p_question_id bigint, p_reason text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('moderator');
  v_reason text := private.require_reason(p_reason);
  v_q public.questions;
begin
  select * into v_q from public.questions where id = p_question_id for update;
  if not found then
    raise exception 'Question not found' using errcode = 'P0002';
  end if;
  perform private.assert_no_conflict(v_actor, p_question_id);
  if v_q.status <> 'published' then
    raise exception 'Only published questions can be demoted' using errcode = '22023';
  end if;
  if v_q.demoted_at is not null then
    raise exception 'This question is already demoted' using errcode = '22023';
  end if;

  update public.questions set demoted_at = now(), demote_reason = v_reason where id = p_question_id;
  perform private.log_action(v_actor, p_question_id, 'demote', v_reason);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.mod_undemote(p_question_id bigint, p_reason text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('editor');
  v_reason text := private.require_reason(p_reason);
  v_q public.questions;
begin
  select * into v_q from public.questions where id = p_question_id for update;
  if not found then
    raise exception 'Question not found' using errcode = 'P0002';
  end if;
  perform private.assert_no_conflict(v_actor, p_question_id);
  if v_q.demoted_at is null then
    raise exception 'This question is not demoted' using errcode = '22023';
  end if;

  update public.questions set demoted_at = null, demote_reason = null where id = p_question_id;
  perform private.log_action(v_actor, p_question_id, 'undemote', v_reason,
    jsonb_build_object('previous_reason', v_q.demote_reason));
  return jsonb_build_object('ok', true);
end $$;

-- Stop new names on a question while it's checked. The note is shown publicly.
create or replace function public.mod_freeze(p_question_id bigint, p_note text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('moderator');
  v_note text := private.require_reason(p_note);
  v_q public.questions;
begin
  select * into v_q from public.questions where id = p_question_id for update;
  if not found then
    raise exception 'Question not found' using errcode = 'P0002';
  end if;
  perform private.assert_no_conflict(v_actor, p_question_id);
  if v_q.status <> 'published' then
    raise exception 'Only published questions can be frozen' using errcode = '22023';
  end if;
  if v_q.frozen_at is not null then
    raise exception 'This question is already frozen' using errcode = '22023';
  end if;

  update public.questions set frozen_at = now() where id = p_question_id;
  insert into public.integrity_notes (question_id, body, created_by)
  values (p_question_id, v_note, v_actor);
  perform private.log_action(v_actor, p_question_id, 'freeze', v_note);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.mod_unfreeze(p_question_id bigint, p_note text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('editor');
  v_note text := private.require_reason(p_note);
  v_q public.questions;
begin
  select * into v_q from public.questions where id = p_question_id for update;
  if not found then
    raise exception 'Question not found' using errcode = 'P0002';
  end if;
  perform private.assert_no_conflict(v_actor, p_question_id);
  if v_q.frozen_at is null then
    raise exception 'This question is not frozen' using errcode = '22023';
  end if;

  update public.questions set frozen_at = null where id = p_question_id;
  insert into public.integrity_notes (question_id, body, created_by)
  values (p_question_id, v_note, v_actor);
  perform private.log_action(v_actor, p_question_id, 'unfreeze', v_note);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.mod_add_note(p_question_id bigint, p_note text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('editor');
  v_note text := private.require_reason(p_note);
  v_q public.questions;
begin
  select * into v_q from public.questions where id = p_question_id;
  if not found then
    raise exception 'Question not found' using errcode = 'P0002';
  end if;
  perform private.assert_no_conflict(v_actor, p_question_id);
  if v_q.status not in ('published', 'selected', 'sent') then
    raise exception 'Notes can only be added to public questions' using errcode = '22023';
  end if;

  insert into public.integrity_notes (question_id, body, created_by)
  values (p_question_id, v_note, v_actor);
  perform private.log_action(v_actor, p_question_id, 'add_note', v_note);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.mod_acknowledge_alert(p_alert_id bigint, p_note text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('moderator');
  v_note text := private.require_reason(p_note);
  v_alert public.integrity_alerts;
begin
  select * into v_alert from public.integrity_alerts where id = p_alert_id for update;
  if not found then
    raise exception 'Alert not found' using errcode = 'P0002';
  end if;
  if v_alert.acknowledged_at is not null then
    raise exception 'This alert was already acknowledged' using errcode = '22023';
  end if;

  update public.integrity_alerts
  set acknowledged_by = v_actor, acknowledged_at = now(), acknowledge_note = v_note
  where id = p_alert_id;
  perform private.log_action(v_actor, v_alert.question_id, 'acknowledge_alert', v_note,
    jsonb_build_object('alert_id', p_alert_id, 'kind', v_alert.kind));
  return jsonb_build_object('ok', true);
end $$;

-- Team. The admin area calls team_register_device after every two-step sign-in.
create or replace function public.team_register_device(p_device text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('moderator');
begin
  insert into public.team_devices (user_id, device_hash)
  values (v_actor, private.device_hash(p_device))
  on conflict do nothing;
end $$;

-- Any team member can declare a link to a candidate or party in a race.
-- Only an admin can remove a declaration.
create or replace function public.team_declare_conflict(p_race_id bigint, p_description text)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('moderator');
  v_description text := private.require_reason(p_description);
begin
  insert into public.team_conflicts (user_id, race_id, description)
  values (v_actor, p_race_id, v_description)
  on conflict (user_id, race_id) do update set description = excluded.description;
  perform private.log_action(v_actor, null, 'declare_conflict', v_description,
    jsonb_build_object('race_id', p_race_id));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_remove_conflict(p_user_id uuid, p_race_id bigint, p_reason text)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('admin');
  v_reason text := private.require_reason(p_reason);
  v_removed integer;
begin
  delete from public.team_conflicts where user_id = p_user_id and race_id = p_race_id;
  get diagnostics v_removed = row_count;
  if v_removed = 0 then
    raise exception 'No such declaration' using errcode = 'P0002';
  end if;
  perform private.log_action(v_actor, null, 'remove_conflict', v_reason,
    jsonb_build_object('user_id', p_user_id, 'race_id', p_race_id));
  return jsonb_build_object('ok', true);
end $$;

-- Add or update a team member. The user must already exist in Supabase Auth (invited).
create or replace function public.admin_set_member(
  p_user_id uuid,
  p_display_name text,
  p_role text,
  p_active boolean,
  p_reason text
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_actor uuid := private.require_role('admin');
  v_reason text := private.require_reason(p_reason);
begin
  if p_role not in ('moderator', 'editor', 'admin') then
    raise exception 'Unknown role' using errcode = '22023';
  end if;

  insert into public.team_members (user_id, display_name, role, active)
  values (p_user_id, btrim(p_display_name), p_role, p_active)
  on conflict (user_id) do update
    set display_name = excluded.display_name, role = excluded.role, active = excluded.active;

  if not exists (select 1 from public.team_members where role = 'admin' and active) then
    raise exception 'There must be at least one active admin' using errcode = '22023';
  end if;

  perform private.log_action(v_actor, null, 'set_member', v_reason,
    jsonb_build_object('user_id', p_user_id, 'role', p_role, 'active', p_active));
  return jsonb_build_object('ok', true);
end $$;

-- Integrity view: names per time bucket for one question (including names later removed).
create or replace function public.team_question_timeline(
  p_question_id bigint,
  p_hours integer default 48,
  p_bucket_minutes integer default 10
) returns table (bucket timestamptz, names bigint)
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_bucket interval := make_interval(mins => least(greatest(p_bucket_minutes, 1), 1440));
begin
  perform private.require_role('moderator');
  return query
    select date_bin(v_bucket, b.created_at, timestamptz '2026-01-01') as bucket, count(*)
    from public.backings b
    where b.question_id = p_question_id
      and b.created_at > now() - make_interval(hours => least(greatest(p_hours, 1), 24 * 60))
    group by 1
    order by 1;
end $$;

-- Integrity view: the networks behind a question's recent names, as anonymous labels.
create or replace function public.team_question_networks(
  p_question_id bigint,
  p_minutes integer default 60
) returns table (network text, names bigint, share numeric)
language plpgsql stable security definer
set search_path = ''
as $$
begin
  perform private.require_role('moderator');
  return query
    with recent as (
      select b.network_hash, count(*) as n
      from public.backings b
      where b.question_id = p_question_id
        and b.created_at > now() - make_interval(mins => least(greatest(p_minutes, 1), 1440))
      group by b.network_hash
    ), total as (select sum(n) as t from recent)
    select 'Network ' || row_number() over (order by r.n desc),
           r.n,
           round(r.n / nullif(total.t, 0), 3)
    from recent r, total
    order by r.n desc
    limit 10;
end $$;
