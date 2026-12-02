-- Who can see and do what. Everything here is attempted through the same roles the
-- Data API uses.
begin;

do $$
declare
  v_race bigint;
  v_pub bigint;
  v_review bigint;
  v_member uuid;
  v_n integer;
begin
  v_race := tests.make_race();
  v_pub := tests.make_question(v_race, 'How will you fix electricity supply in Kwara?');
  v_review := tests.make_question(v_race, 'This one is still waiting for review', 'in_review');
  insert into public.questions (race_id, text, original_text, status, decline_rule)
  values (v_race, 'A declined question about someone', 'A declined question about someone',
          'declined', 'allegation');
  v_member := tests.make_member('moderator');

  -- The public (anon).
  perform tests.as_anon();
  select count(*) into v_n from public.questions where race_id = v_race;
  perform tests.eq(v_n, 1, 'the public sees only the published question');
  perform tests.raises('select submitter_device_hash from public.questions', '42501',
    'the public cannot read device hashes');
  perform tests.raises('select flags from public.questions', '42501',
    'the public cannot read moderation flags');
  perform tests.raises('select original_text from public.questions', '42501',
    'the public cannot read text as submitted');
  perform tests.raises('select decline_rule, decline_note from public.questions', '42501',
    'the public cannot read decline details');
  perform tests.raises('select created_by from public.integrity_notes', '42501',
    'the public cannot see which team member wrote a note');
  perform tests.raises('select 1 from public.backings', '42501',
    'the public cannot read names');
  perform tests.raises('select 1 from public.moderation_actions', '42501',
    'the public cannot read the action log');
  perform tests.raises('select 1 from public.team_members', '42501',
    'the public cannot read the team');
  perform tests.raises('select 1 from public.integrity_alerts', '42501',
    'the public cannot read alerts');
  perform tests.raises(format('update public.questions set backing_count = 999999 where id = %s', v_pub),
    '42501', 'the public cannot change counts');
  perform tests.raises(format(
    'insert into public.questions (race_id, text, original_text) values (%s, %L, %L)',
    v_race, 'A sneaky question text', 'A sneaky question text'),
    '42501', 'the public cannot insert questions');
  perform tests.raises(format('select public.add_backing(%s, %L, %L::inet)',
    v_pub, tests.dev(1), '102.89.1.1'),
    '42501', 'the public cannot add names without the server');
  perform tests.raises(format('select public.submit_question(%s, %L, %L, %L, %L::inet)',
    v_race, 'A question sent around the server', 'en', tests.dev(1), '102.89.1.1'),
    '42501', 'the public cannot suggest questions without the server');
  perform tests.raises(format('select public.mod_approve(%s)', v_review),
    '42501', 'the public cannot moderate');
  perform tests.raises('select private.is_team_member()', '42501',
    'the public cannot call private helpers');
  select count(*) into v_n from public.similar_questions(v_race, 'electricity supply');
  perform tests.eq(v_n, 1, 'the public can search similar published questions');
  perform tests.as_postgres();

  -- Signed in, but not on the team.
  perform tests.as_user(gen_random_uuid());
  select count(*) into v_n from public.questions where race_id = v_race;
  perform tests.eq(v_n, 0, 'a signed-in non-member sees no questions');
  perform tests.raises(format('select public.mod_approve(%s)', v_review),
    '42501', 'a non-member cannot moderate');
  perform tests.as_postgres();

  -- On the team, but without two-step verification.
  perform tests.as_user(v_member, 'aal1');
  select count(*) into v_n from public.questions where race_id = v_race;
  perform tests.eq(v_n, 0, 'a team member without two-step verification sees nothing');
  perform tests.raises(format('select public.mod_approve(%s)', v_review),
    '42501', 'a team member without two-step verification cannot moderate');
  perform tests.as_postgres();

  -- On the team, with two-step verification.
  perform tests.as_user(v_member, 'aal2');
  select count(*) into v_n from public.questions where race_id = v_race;
  perform tests.eq(v_n, 3, 'a team member sees questions in every status');
  perform tests.raises('select 1 from public.backings', '42501',
    'the team cannot read individual names either');
  perform tests.raises('select 1 from public.team_devices', '42501',
    'the team cannot read device hashes');
  perform tests.raises(format('update public.questions set status = %L where id = %s', 'published', v_review),
    '42501', 'the team cannot write tables directly, only through functions');
  perform tests.raises(format('select public.add_backing(%s, %L, %L::inet)',
    v_pub, tests.dev(1), '102.89.1.1'),
    '42501', 'the team cannot add names without the server');
  perform tests.as_postgres();

  -- A deactivated member loses access.
  update public.team_members set active = false where user_id = v_member;
  perform tests.as_user(v_member, 'aal2');
  select count(*) into v_n from public.questions where race_id = v_race;
  perform tests.eq(v_n, 0, 'a deactivated member sees nothing');
  perform tests.as_postgres();

  -- No column anywhere in public can hold a raw IP address.
  select count(*) into v_n from information_schema.columns
  where table_schema = 'public' and data_type in ('inet', 'cidr');
  perform tests.eq(v_n, 0, 'no table stores IP addresses');

  -- A function added later is not callable by the public until a migration grants it.
  execute 'create function public.tmp_new_function() returns int language sql as $f$ select 1 $f$';
  perform tests.as_anon();
  perform tests.raises('select public.tmp_new_function()', '42501',
    'new functions are private by default');
  perform tests.as_postgres();

  -- Every table in public has row-level security on.
  select count(*) into v_n from pg_tables
  where schemaname = 'public' and not rowsecurity;
  perform tests.eq(v_n, 0, 'every public table has row-level security');
end $$;

rollback;
