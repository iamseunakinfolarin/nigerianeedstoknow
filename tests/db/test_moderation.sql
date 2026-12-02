-- Moderation: approve, typo fix, decline, merge, demote, freeze, notes, roles,
-- conflicts and the append-only log.
begin;

do $$
declare
  v_race bigint;
  v_other_race bigint;
  m uuid; e uuid; a uuid;
  t bigint; p0 bigint; p2 bigint; s bigint; v_other_q bigint;
  r jsonb;
  v_n integer;
  v_q public.questions;
begin
  v_race := tests.make_race();
  v_other_race := tests.make_race('open', 'OY');
  m := tests.make_member('moderator');
  e := tests.make_member('editor');
  a := tests.make_member('admin');

  t := tests.make_question(v_race, 'Target: how will you fix electricity supply?');
  p2 := tests.make_question(v_race, 'Source: how will you fix light for everybody?');
  p0 := tests.make_question(v_race, 'Older copy: how will you fix power?');
  v_other_q := tests.make_question(v_other_race, 'A question in another race entirely');
  update public.questions set status = 'merged', merged_into_id = p2 where id = p0;

  perform tests.as_service();
  perform public.add_backing(t, tests.dev(1), '102.89.1.1');
  perform public.add_backing(t, tests.dev(2), '102.89.1.1');
  perform public.add_backing(p2, tests.dev(2), '102.89.1.1');
  perform public.add_backing(p2, tests.dev(3), '102.89.1.1');
  r := public.submit_question(v_race, 'How will you fund state universities properly?', 'en', tests.dev(30), '102.89.1.1');
  s := (r ->> 'id')::bigint;
  perform tests.as_postgres();

  -- Approve: published, logged, and the asker counts as the first name.
  perform tests.as_user(m);
  r := public.mod_approve(s);
  perform tests.eq(r ->> 'status', 'published', 'a moderator approves a question');
  perform tests.raises(format('select public.mod_approve(%s)', s), '22023',
    'a published question cannot be approved twice');
  perform tests.as_postgres();
  select * into v_q from public.questions where id = s;
  perform tests.ok(v_q.published_at is not null, 'approval sets the publish time');
  perform tests.eq(v_q.backing_count, 1, 'the person who asked counts as the first name');
  select count(*) into v_n from public.moderation_actions
  where question_id = s and action = 'approve' and actor_id = m;
  perform tests.eq(v_n, 1, 'approval is logged with who did it');

  -- Typo fixes only.
  perform tests.as_service();
  r := public.submit_question(v_race, 'How will u fix power supply in Kwara state?', 'en', tests.dev(31), '102.89.1.1');
  s := (r ->> 'id')::bigint;
  perform tests.as_user(m);
  perform tests.raises(format('select public.mod_approve(%s, %L, %L)', s, 'Fix', 'Completely different text about something else'),
    '22023', 'a rewrite is refused as a typo fix');
  r := public.mod_approve(s, 'Fixed a typo', 'How will you fix power supply in Kwara state?');
  perform tests.as_postgres();
  select * into v_q from public.questions where id = s;
  perform tests.eq(v_q.text, 'How will you fix power supply in Kwara state?', 'the typo fix is applied');
  perform tests.eq(v_q.original_text, 'How will u fix power supply in Kwara state?', 'the original is kept');
  select count(*) into v_n from public.moderation_actions
  where question_id = s and action = 'approve_with_edit' and details ? 'before' and details ? 'after';
  perform tests.eq(v_n, 1, 'the edit is logged with before and after');

  -- Decline: must name the rule. The person who asked can see it; the public cannot.
  perform tests.as_service();
  r := public.submit_question(v_race, 'Who among you candidates is the most corrupt?', 'en', tests.dev(32), '102.89.1.1');
  s := (r ->> 'id')::bigint;
  perform tests.as_user(m);
  perform tests.raises(format('select public.mod_decline(%s, %L)', s, 'because'), '22023',
    'declining needs one of the rules');
  r := public.mod_decline(s, 'allegation', 'Asks candidates to accuse each other');
  perform tests.eq(r ->> 'status', 'declined', 'a moderator declines a question');
  perform tests.as_service();
  r := public.my_submissions(tests.dev(32));
  perform tests.eq(r -> 0 ->> 'decline_rule', 'allegation', 'the asker sees which rule was broken');
  perform tests.as_anon();
  select count(*) into v_n from public.questions where id = s;
  perform tests.eq(v_n, 0, 'declined questions are not public');
  perform tests.as_postgres();

  -- Merge: names move, a device that backed both keeps one, chains are flattened.
  perform tests.as_user(m);
  perform tests.raises(format('select public.mod_merge(%s, %s, %L)', p2, s, 'Same question'),
    '22023', 'cannot merge into a question that is not published');
  r := public.mod_merge(p2, t, 'Same question as the electricity one');
  perform tests.eq((r ->> 'names_moved')::int, 1, 'names that were only on the source move');
  perform tests.eq((r ->> 'duplicate_names_removed')::int, 1, 'a device that backed both keeps one name');
  perform tests.as_postgres();
  select * into v_q from public.questions where id = t;
  perform tests.eq(v_q.backing_count, 3, 'the target count updates straight away');
  select * into v_q from public.questions where id = p2;
  perform tests.eq(v_q.status, 'merged', 'the source is marked merged');
  perform tests.eq(v_q.backing_count, 0, 'the source has no names left');
  select * into v_q from public.questions where id = p0;
  perform tests.eq(v_q.merged_into_id, t, 'questions merged into the source now point to the target');

  perform tests.as_user(m);
  perform tests.raises(format('select public.mod_merge(%s, %s, %L)', v_other_q, t, 'Same question'),
    '22023', 'cannot merge across races');
  perform tests.as_postgres();

  -- Demote: moderators can, only editors can reverse it.
  perform tests.as_user(m);
  perform tests.raises(format('select public.mod_demote(%s, %L)', t, ''), '22023', 'demoting needs a reason');
  r := public.mod_demote(t, 'Not answerable by every candidate');
  perform tests.raises(format('select public.mod_undemote(%s, %L)', t, 'Changed my mind'), '42501',
    'a moderator cannot reverse a demotion');
  perform tests.as_user(e);
  r := public.mod_undemote(t, 'Reviewed again, it is fine');
  perform tests.as_postgres();
  select * into v_q from public.questions where id = t;
  perform tests.ok(v_q.demoted_at is null and v_q.demote_reason is null, 'an editor reverses a demotion');

  -- Freeze: stops names, posts a public note. Only editors can unfreeze.
  perform tests.as_user(m);
  r := public.mod_freeze(t, 'Unusual burst of names from one network. Checking.');
  perform tests.as_service();
  r := public.add_backing(t, tests.dev(9), '102.89.1.1');
  perform tests.eq(r ->> 'reason', 'frozen', 'a frozen question takes no new names');
  perform tests.as_user(m);
  perform tests.raises(format('select public.mod_unfreeze(%s, %L)', t, 'All clear now'), '42501',
    'a moderator cannot unfreeze');
  perform tests.raises(format('select public.mod_add_note(%s, %L)', t, 'A standalone note'), '42501',
    'a moderator cannot post a standalone note');
  perform tests.as_user(e);
  r := public.mod_unfreeze(t, 'Checked: the names came from a university network. All clear.');
  r := public.mod_add_note(t, 'Merged with a near-identical question on the same day.');
  perform tests.as_anon();
  select count(*) into v_n from public.integrity_notes where question_id = t;
  perform tests.eq(v_n, 3, 'freeze, unfreeze and the note are all public');
  perform tests.as_postgres();

  -- Declared conflicts block a member in that race until an admin removes them.
  perform tests.as_service();
  r := public.submit_question(v_race, 'How will you make healthcare affordable?', 'en', tests.dev(33), '102.89.1.1');
  s := (r ->> 'id')::bigint;
  perform tests.as_user(m);
  r := public.team_declare_conflict(v_race, 'My cousin works for a campaign in this race');
  perform tests.raises(format('select public.mod_approve(%s)', s), '42501',
    'a declared conflict blocks the member in that race');
  perform tests.as_user(e);
  perform tests.raises(format('select public.admin_remove_conflict(%L, %s, %L)', m, v_race, 'Checked'),
    '42501', 'only an admin can remove a declared conflict');
  perform tests.as_user(a);
  r := public.admin_remove_conflict(m, v_race, 'The relative left the campaign');
  perform tests.as_user(m);
  r := public.mod_approve(s);
  perform tests.eq(r ->> 'ok', 'true', 'once removed, the member can act again');
  perform tests.as_postgres();

  -- Questions suggested or backed from a member's devices are off limits to them.
  perform tests.as_user(m);
  perform public.team_register_device(tests.dev(40));
  perform tests.as_user(e);
  perform public.team_register_device(tests.dev(41));
  perform tests.as_service();
  r := public.submit_question(v_race, 'How will you support small farmers with storage?', 'en', tests.dev(40), '102.89.1.1');
  s := (r ->> 'id')::bigint;
  perform tests.as_user(m);
  perform tests.raises(format('select public.mod_approve(%s)', s), '42501',
    'a member cannot approve a question they suggested');
  perform tests.as_user(e);
  r := public.mod_approve(s);
  perform tests.as_service();
  perform public.add_backing(s, tests.dev(41), '102.89.1.1');
  perform tests.as_user(e);
  perform tests.raises(format('select public.mod_demote(%s, %L)', s, 'Testing the rule'), '42501',
    'a member cannot act on a question they backed');
  perform tests.as_postgres();

  -- Team management is for admins, and there is always an active admin.
  perform tests.as_user(e);
  perform tests.raises(format('select public.admin_set_member(%L, %L, %L, true, %L)', m, 'M', 'admin', 'Promote'),
    '42501', 'only admins manage the team');
  perform tests.as_user(a);
  r := public.admin_set_member(m, 'Moderator M', 'editor', true, 'Promoted after training');
  perform tests.raises(format('select public.admin_set_member(%L, %L, %L, false, %L)', a, 'A', 'admin', 'Leaving'),
    '22023', 'the last active admin cannot be removed');
  perform tests.as_postgres();
  select count(*) into v_n from public.team_members where user_id = m and role = 'editor';
  perform tests.eq(v_n, 1, 'an admin changes a member''s role');

  -- Integrity view functions are team-only.
  perform tests.as_user(e);
  select count(*) into v_n from public.team_question_timeline(t);
  perform tests.ok(v_n >= 1, 'the team can see names over time');
  select count(*) into v_n from public.team_question_networks(t);
  perform tests.ok(v_n >= 1, 'the team can see network shares');
  perform tests.as_anon();
  perform tests.raises(format('select * from public.team_question_timeline(%s)', t), '42501',
    'the public cannot see names over time');
  perform tests.as_postgres();

  -- Alerts are acknowledged once, with a note.
  insert into public.integrity_alerts (question_id, kind) values (t, 'spike') returning id into v_n;
  perform tests.as_user(e);
  r := public.mod_acknowledge_alert(v_n, 'Checked: a TV segment mentioned the question');
  perform tests.raises(format('select public.mod_acknowledge_alert(%s, %L)', v_n, 'Again please'), '22023',
    'an alert is acknowledged only once');
  perform tests.as_postgres();

  -- The log and the notes are append-only, even for the database owner.
  perform tests.raises('update public.moderation_actions set reason = ''edited''', '42501',
    'log entries cannot be edited');
  perform tests.raises('delete from public.moderation_actions', '42501',
    'log entries cannot be deleted');
  perform tests.raises('truncate public.moderation_actions cascade', '42501',
    'the log cannot be emptied');
  perform tests.raises('update public.integrity_notes set body = ''edited''', '42501',
    'integrity notes cannot be edited');
  select count(*) into v_n from public.moderation_actions;
  perform tests.ok(v_n >= 15, 'every action above was logged');
end $$;

rollback;
