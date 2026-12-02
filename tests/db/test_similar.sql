-- Similar questions as someone types: published, ranked, and only public rows.
begin;

do $$
declare
  v_race bigint;
  q_power bigint;
  q_food bigint;
  v_top bigint;
  v_n integer;
begin
  v_race := tests.make_race();
  q_power := tests.make_question(v_race, 'How will you fix electricity supply so homes get power every day?');
  q_food := tests.make_question(v_race, 'What will you do to bring down the price of food?');
  perform tests.make_question(v_race, 'How will you fix electricity supply in the north?', 'in_review');
  v_top := tests.make_question(v_race, 'How will you fix electricity supply and the grid?');
  update public.questions set demoted_at = now(), demote_reason = 'test' where id = v_top;

  perform tests.as_anon();
  select id into v_top from public.similar_questions(v_race, 'fix electricity supply') limit 1;
  perform tests.eq(v_top, q_power, 'the closest published question comes first');
  select count(*) into v_n from public.similar_questions(v_race, 'fix electricity supply');
  perform tests.eq(v_n, 1, 'questions in review and demoted questions are not suggested');
  select id into v_top from public.similar_questions(v_race, 'price of foood') limit 1;
  perform tests.eq(v_top, q_food, 'small spelling mistakes still match');
  select count(*) into v_n from public.similar_questions(v_race, 'abc');
  perform tests.eq(v_n, 0, 'very short input returns nothing');
  select count(*) into v_n from public.similar_questions(v_race, 'How will you');
  perform tests.eq(v_n, 0, 'the usual opening words alone match nothing');
  select id into v_top from public.similar_questions(v_race, 'How will you fix electricity') limit 1;
  perform tests.eq(v_top, q_power, 'opening words are ignored, the topic still matches');
  select id into v_top from public.similar_questions(v_race, 'Wetin you go do about food price') limit 1;
  perform tests.eq(v_top, q_food, 'Pidgin openings are ignored too');
  perform tests.as_postgres();
end $$;

rollback;
