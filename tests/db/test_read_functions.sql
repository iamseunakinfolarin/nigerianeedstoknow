-- Page-level read functions return only what the public may see.
begin;

do $$
declare
  v_race bigint;
  q1 bigint; q2 bigint; q_review bigint; q_demoted bigint; q_merged bigint; q_declined bigint;
  v_member uuid;
  r jsonb;
begin
  v_race := tests.make_race();
  q1 := tests.make_question(v_race, 'How will you fix electricity supply?');
  q2 := tests.make_question(v_race, 'How will you bring down food prices?');
  q_review := tests.make_question(v_race, 'Still waiting for review here', 'in_review');
  q_demoted := tests.make_question(v_race, 'A demoted question for testing');
  q_merged := tests.make_question(v_race, 'How will you fix light for us?');
  insert into public.questions (race_id, text, original_text, status, decline_rule)
  values (v_race, 'A declined question about a person', 'A declined question about a person',
          'declined', 'allegation') returning id into q_declined;
  update public.questions set backing_count = 10 where id = q1;
  update public.questions set backing_count = 25, frozen_at = now() where id = q2;
  update public.questions set demoted_at = now(), demote_reason = 'Not for every candidate' where id = q_demoted;
  update public.questions set status = 'merged', merged_into_id = q1 where id = q_merged;
  v_member := tests.make_member('moderator');
  insert into public.integrity_notes (question_id, body, created_by) values (q2, 'Checking a burst.', v_member);
  insert into public.question_state_counts (question_id, state_code, backing_count)
  values (q1, 'LA', 6), (q1, 'KN', 2);

  perform tests.as_anon();

  r := public.board(v_race);
  perform tests.eq(jsonb_array_length(r -> 'questions'), 2, 'the board lists published, ranked questions only');
  perform tests.eq((r -> 'questions' -> 0 ->> 'id')::bigint, q2, 'the most-asked question comes first');
  perform tests.eq((r -> 'questions' -> 0 ->> 'frozen')::boolean, true, 'frozen questions are marked');
  perform tests.eq(r -> 'demoted' -> 0 ->> 'demote_reason', 'Not for every candidate', 'demoted questions are listed with their reason');
  perform tests.ok(r::text !~ 'submitter|flags|original_text|decline', 'the board leaks no private fields');

  r := public.question_page(q1);
  perform tests.eq((r -> 'rank')::int, 2, 'the question page shows the rank');
  perform tests.eq(jsonb_array_length(r -> 'states'), 2, 'the question page shows states');
  perform tests.eq(r -> 'states' -> 0 ->> 'name', 'Lagos', 'states are ordered by count');

  r := public.question_page(q2);
  perform tests.eq(r -> 'notes' -> 0 ->> 'body', 'Checking a burst.', 'integrity notes are shown');
  perform tests.ok((r -> 'notes' -> 0) ? 'created_by' = false, 'the note author is not shown');

  r := public.question_page(q_demoted);
  perform tests.ok(r -> 'rank' = 'null'::jsonb, 'demoted questions have no rank');

  r := public.question_page(q_merged);
  perform tests.eq((r -> 'question' ->> 'merged_into_id')::bigint, q1, 'merged questions point to where they went');

  perform tests.ok(public.question_page(q_review) is null, 'questions in review are not visible');
  perform tests.ok(public.question_page(q_declined) is null, 'declined questions are not visible');

  r := public.live_counts(v_race);
  perform tests.eq((r -> 'counts' ->> q2::text)::int, 25, 'live counts include each ranked question');
  perform tests.eq(r -> 'frozen' -> 0, to_jsonb(q2), 'live counts list frozen questions');

  r := public.question_count(q1);
  perform tests.eq((r ->> 'count')::int, 10, 'the single-question count is returned');
  perform tests.ok(public.question_count(q_review) is null, 'no count for questions in review');

  perform tests.as_postgres();
end $$;

rollback;
