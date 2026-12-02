-- Suggesting questions: length, clean-up, automatic flags, limits.
begin;

do $$
declare
  v_race bigint;
  v_closed bigint;
  r jsonb;
  v_q public.questions;
  i integer;
begin
  v_race := tests.make_race();
  v_closed := tests.make_race('locked', 'OY');
  perform tests.make_question(v_race, 'How will you fix electricity supply so homes get power every day?');

  perform tests.as_service();

  r := public.submit_question(v_race, '  How will you   fund primary   schools?  ', 'en', tests.dev(1), '102.89.1.1');
  perform tests.eq(r ->> 'ok', 'true', 'a question is accepted');
  perform tests.eq(r ->> 'status', 'in_review', 'new questions wait for review');
  perform tests.as_postgres();
  select * into v_q from public.questions where id = (r ->> 'id')::bigint;
  perform tests.eq(v_q.text, 'How will you fund primary schools?', 'extra spaces are removed');
  perform tests.eq(v_q.original_text, v_q.text, 'the submitted text is kept');
  perform tests.eq(v_q.flags, '{}'::text[], 'a clean question has no flags');
  perform tests.ok(v_q.submitter_device_hash is not null and v_q.submitter_network_hash is not null,
    'the device and network are recorded as hashes');

  perform tests.as_service();
  r := public.submit_question(v_race, 'Too short', 'en', tests.dev(2), '102.89.1.1');
  perform tests.eq(r ->> 'reason', 'too_short', 'questions under 10 characters are refused');
  r := public.submit_question(v_race, repeat('a', 201), 'en', tests.dev(2), '102.89.1.1');
  perform tests.eq(r ->> 'reason', 'too_long', 'questions over 200 characters are refused');
  r := public.submit_question(v_closed, 'How will you fix the roads in Oyo?', 'en', tests.dev(2), '102.89.1.1');
  perform tests.eq(r ->> 'reason', 'closed', 'closed races take no questions');

  r := public.submit_question(v_race, 'Call me on 08031234567 about youth jobs please', 'en', tests.dev(3), '102.89.1.1');
  perform tests.as_postgres();
  select * into v_q from public.questions where id = (r ->> 'id')::bigint;
  perform tests.ok('phone_number' = any (v_q.flags), 'phone numbers are flagged');

  perform tests.as_service();
  r := public.submit_question(v_race, 'Email me at someone@example.com about it', 'en', tests.dev(4), '102.89.1.1');
  perform tests.as_postgres();
  select * into v_q from public.questions where id = (r ->> 'id')::bigint;
  perform tests.ok('email' = any (v_q.flags), 'email addresses are flagged');

  perform tests.as_service();
  r := public.submit_question(v_race, 'Why are all these politicians thieves who stole our money?', 'en', tests.dev(5), '102.89.1.1');
  perform tests.as_postgres();
  select * into v_q from public.questions where id = (r ->> 'id')::bigint;
  perform tests.ok('allegation' = any (v_q.flags), 'allegation words are flagged');

  perform tests.as_service();
  r := public.submit_question(v_race, 'How will you fix electricity supply so homes get power daily?', 'en', tests.dev(6), '102.89.1.1');
  perform tests.as_postgres();
  select * into v_q from public.questions where id = (r ->> 'id')::bigint;
  perform tests.ok('possible_duplicate' = any (v_q.flags), 'near copies of existing questions are flagged');

  perform tests.as_service();
  r := public.submit_question(v_race, 'Wetin you go do about the price of garri?', 'pcm', tests.dev(7), '102.89.1.1');
  perform tests.as_postgres();
  select * into v_q from public.questions where id = (r ->> 'id')::bigint;
  perform tests.eq(v_q.language, 'pcm', 'Pidgin is recorded');

  perform tests.as_service();
  r := public.submit_question(v_race, 'Another question in an unknown language code', 'xx', tests.dev(8), '102.89.1.1');
  perform tests.as_postgres();
  select * into v_q from public.questions where id = (r ->> 'id')::bigint;
  perform tests.eq(v_q.language, 'en', 'unknown languages default to English');

  -- Five suggestions per device per day.
  perform tests.as_service();
  for i in 1..5 loop
    r := public.submit_question(v_race, 'Limit test question number ' || i || ' about schools', 'en', tests.dev(20), '41.58.1.1');
    perform tests.eq(r ->> 'ok', 'true', 'suggestion ' || i || ' of 5 is accepted');
  end loop;
  r := public.submit_question(v_race, 'Limit test question number 6 about schools', 'en', tests.dev(20), '41.58.1.1');
  perform tests.eq(r ->> 'reason', 'device_limit', 'a sixth suggestion in a day is refused');

  r := public.my_submissions(tests.dev(20));
  perform tests.eq(jsonb_array_length(r), 5, 'a device can see its own suggestions');
  perform tests.eq(r -> 0 ->> 'status', 'in_review', 'and their status');
  perform tests.as_postgres();
end $$;

rollback;
