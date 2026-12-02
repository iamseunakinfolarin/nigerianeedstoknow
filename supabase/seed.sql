-- SAMPLE DATA FOR DEVELOPMENT AND PREVIEWS ONLY. Never load this into production.
--
-- About 40 questions for the presidential race in English and Pidgin, across every
-- status, roughly 50,000 synthetic names, and a fake burst of names from one network
-- on one question so the integrity view has something to show.

do $$
declare
  v_race bigint;
  v_mod uuid := '00000000-0000-4000-8000-000000000001';
  v_states text[] := array[
    'LA','LA','LA','LA','LA','LA','LA','LA','KN','KN','KN','KN','KN','FC','FC','FC','FC',
    'RI','RI','RI','OY','OY','OY','KD','KD','KD','EN','EN','AN','AN','DE','DE','OG','OG',
    'AB','AD','AK','BA','BY','BE','BO','CR','EB','ED','EK','GO','IM','JI','KT','KE','KO',
    'KW','NA','NI','ON','OS','PL','SO','TA','YO','ZA'];
  rec record;
  v_id bigint;
  v_ids bigint[] := '{}';
  r jsonb;
begin
  select id into v_race from public.races
  where type = 'presidential' and election_date = date '2027-01-16';
  if v_race is null then
    raise exception 'Presidential race missing: run the migrations first';
  end if;
  if exists (select 1 from public.questions where race_id = v_race) then
    raise notice 'Sample questions already loaded, skipping';
    return;
  end if;

  -- A sample moderator so seeded notes and log entries have an author.
  begin
    insert into auth.users (id, email) values (v_mod, 'sample-moderator@example.invalid')
    on conflict (id) do nothing;
    insert into public.team_members (user_id, display_name, role)
    values (v_mod, 'Sample moderator (seed data)', 'editor')
    on conflict (user_id) do nothing;
  exception when others then
    raise notice 'Could not create the sample moderator (%), skipping notes and log', sqlerrm;
    v_mod := null;
  end;

  -- Published questions, with the number of sample names each should get.
  for rec in
    select * from (values
      (1,  'How will you fix electricity supply so homes and businesses get power every day?', 'en', 12431),
      (2,  'What will you do in your first 100 days to bring down the price of food?', 'en', 8920),
      (3,  'How will you stop kidnapping on our highways and in our villages?', 'en', 6105),
      (4,  'Wetin you go do make light dey constant for every area?', 'pcm', 4880),
      (5,  'How will you create jobs for young graduates within your first two years?', 'en', 3310),
      (6,  'What is your plan to end ASUU strikes and keep public universities open?', 'en', 2750),
      (7,  'How you go take reduce the price of fuel and transport?', 'pcm', 2040),
      (8,  'How will you make primary healthcare affordable in every local government?', 'en', 1600),
      (9,  'How will you make farms safe so farmers can return to their land?', 'en', 1250),
      (10, 'How will you stabilise the naira and bring down inflation?', 'en', 990),
      (11, 'What will you do about police brutality, and will you act on the EndSARS panel reports?', 'en', 760),
      (12, 'Will you support state police, and how will it be funded?', 'en', 540),
      (13, 'How will you fix federal roads that have been abandoned for years?', 'en', 410),
      (14, 'Wetin be your plan for the millions of pikin wey no dey go school?', 'pcm', 300),
      (15, 'How you go make sure say minimum wage fit feed family?', 'pcm', 220),
      (16, 'Will you publish the full federal budget and spending online every quarter?', 'en', 160),
      (17, 'How will you protect communities from flooding every rainy season?', 'en', 120),
      (18, 'How will you make internet data cheaper and faster across Nigeria?', 'en', 90),
      (19, 'What is your plan for clean water in rural communities?', 'en', 70),
      (20, 'How will you reduce the cost of governance, including lawmakers'' pay?', 'en', 50),
      (21, 'How will you end oil theft in the Niger Delta?', 'en', 40),
      (22, 'Wetin you go do about doctors and nurses wey dey japa?', 'pcm', 30),
      (23, 'How will you make sure every child can read by age 10?', 'en', 25),
      (24, 'Will you take part in live TV debates with the other candidates?', 'en', 18),
      (25, 'How will you protect women and girls from gender-based violence?', 'en', 12),
      (26, 'How will you help small businesses get loans they can actually afford?', 'en', 9),
      (27, 'What will you do about the cost of rent in our cities?', 'en', 6),
      (28, 'How will you make sure pensions are paid on time?', 'en', 5),
      (29, 'How will you get our refineries working so we stop importing fuel?', 'en', 3),
      (30, 'How will you end clashes between farmers and herders?', 'en', 2),
      (31, 'Will you publish your asset declaration before you take office?', 'en', 5),
      (32, 'How will you undo the damage the current government has done?', 'en', 140)
    ) as t(ord, text, language, names)
    order by ord
  loop
    insert into public.questions (race_id, text, original_text, language, status,
                                  submitter_device_hash, submitter_network_hash,
                                  created_at, published_at)
    values (v_race, rec.text, rec.text, rec.language, 'published',
            extensions.digest('seed-submitter-' || rec.ord, 'sha256'),
            extensions.digest('seed-network-' || (rec.ord % 50), 'sha256'),
            now() - interval '7 days' + rec.ord * interval '1 hour',
            now() - interval '7 days' + rec.ord * interval '1 hour' + interval '20 minutes')
    returning id into v_id;
    v_ids := v_ids || v_id;

    -- Sample names spread over the past week; about 40% don't say their state.
    insert into public.backings (question_id, device_hash, network_hash, state_code, created_at)
    select v_id,
           extensions.digest('seed-device-' || v_id || '-' || g, 'sha256'),
           extensions.digest('seed-network-' || floor(random() * 400)::int, 'sha256'),
           case when random() < 0.4 then null
                else v_states[1 + floor(random() * array_length(v_states, 1))::int] end,
           now() - random() * interval '6 days'
    from generate_series(1, rec.names) g;
  end loop;

  -- Question 8: 1,500 of its names arrived in the last few minutes from one network.
  update public.backings
  set network_hash = extensions.digest('seed-network-burst', 'sha256'),
      created_at = now() - random() * interval '8 minutes'
  where id in (select id from public.backings where question_id = v_ids[8] limit 1500);

  -- Question 32 slipped through and was demoted.
  update public.questions
  set demoted_at = now() - interval '2 days',
      demote_reason = 'Framed against one government''s record, so it is not equally answerable by every candidate. It stays visible but is not ranked.'
  where id = v_ids[32];

  -- A near copy of question 1 that was merged into it.
  insert into public.questions (race_id, text, original_text, language, status, merged_into_id,
                                created_at, published_at)
  values (v_race, 'How will you fix light for Nigerians?', 'How will you fix light for Nigerians?',
          'en', 'merged', v_ids[1], now() - interval '6 days', now() - interval '6 days')
  returning id into v_id;

  -- Two declined questions.
  insert into public.questions (race_id, text, original_text, language, status, decline_rule,
                                decline_note, created_at)
  values
    (v_race, 'Who among you candidates is the most corrupt?', 'Who among you candidates is the most corrupt?',
     'en', 'declined', 'allegation', 'Asks candidates to accuse each other.', now() - interval '3 days'),
    (v_race, 'Na who go win this election sef?', 'Na who go win this election sef?',
     'pcm', 'declined', 'not_policy', 'A prediction, not a policy question.', now() - interval '2 days');

  -- Four questions waiting for review, sent through the same function as the site,
  -- so their automatic flags are real.
  r := public.submit_question(v_race, 'Why are all these politicians thieves who stole our money?', 'en',
         encode(extensions.digest('seed-review-1', 'sha256'), 'hex'), '102.89.10.1');
  r := public.submit_question(v_race, 'Call me on 08000000000 to talk about jobs for young people', 'en',
         encode(extensions.digest('seed-review-2', 'sha256'), 'hex'), '102.89.10.2');
  r := public.submit_question(v_race, 'How will you fix electricity supply in every state?', 'en',
         encode(extensions.digest('seed-review-3', 'sha256'), 'hex'), '102.89.10.3');
  r := public.submit_question(v_race, 'What is your plan for the national health insurance scheme?', 'en',
         encode(extensions.digest('seed-review-4', 'sha256'), 'hex'), '102.89.10.4');

  -- Question 8 is frozen while the burst is checked, with a public note.
  update public.questions set frozen_at = now() - interval '2 minutes' where id = v_ids[8];

  if v_mod is not null then
    insert into public.integrity_notes (question_id, body, created_by) values
      (v_ids[8], 'We saw an unusual burst of names from one network on this question. '
                 'New names are paused while we check. Names already added still count.', v_mod);

    perform private.log_action(v_mod, v_ids[8], 'freeze', 'Unusual burst of names from one network');
    perform private.log_action(v_mod, v_ids[32], 'demote',
      'Framed against one government''s record, so it is not equally answerable by every candidate.');
    perform private.log_action(v_mod, v_id, 'merge', 'Same question as the electricity one',
      jsonb_build_object('into', v_ids[1]));
  end if;

  perform private.refresh_counts();
  perform private.refresh_state_counts();
  perform private.integrity_scan();
end $$;
