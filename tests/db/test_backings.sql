-- Adding and removing names: one per device per question, 3 per race, frozen and
-- closed questions, network limits, and how networks are hashed.
begin;

do $$
declare
  v_race bigint;
  q1 bigint; q2 bigint; q3 bigint; q4 bigint; q_review bigint;
  r jsonb;
  v_n integer;
  v_hash bytea;
begin
  v_race := tests.make_race();
  q1 := tests.make_question(v_race, 'Question one: electricity supply');
  q2 := tests.make_question(v_race, 'Question two: price of food');
  q3 := tests.make_question(v_race, 'Question three: security on highways');
  q4 := tests.make_question(v_race, 'Question four: jobs for graduates');
  q_review := tests.make_question(v_race, 'Question five: still in review', 'in_review');

  perform tests.as_service();

  r := public.add_backing(q1, tests.dev(1), '102.89.34.17', 'la');
  perform tests.eq(r ->> 'ok', 'true', 'a first name is added');
  perform tests.eq((r ->> 'count')::int, 1, 'the reply includes the new count');

  r := public.add_backing(q1, tests.dev(1), '102.89.34.17');
  perform tests.eq(r ->> 'reason', 'already', 'the same device cannot add a second name');

  r := public.add_backing(q2, tests.dev(1), '102.89.34.17');
  perform tests.eq(r ->> 'ok', 'true', 'the device backs a second question');
  r := public.add_backing(q3, tests.dev(1), '102.89.34.17');
  perform tests.eq(r ->> 'ok', 'true', 'the device backs a third question');

  r := public.add_backing(q4, tests.dev(1), '102.89.34.17');
  perform tests.eq(r ->> 'reason', 'limit', 'a device cannot back a fourth question in a race');
  perform tests.eq(jsonb_array_length(r -> 'backed'), 3, 'the reply lists the 3 backed questions');

  r := public.remove_backing(q3, tests.dev(1));
  perform tests.eq(r ->> 'ok', 'true', 'a device can remove its name');
  perform tests.eq(jsonb_array_length(r -> 'backed'), 2, 'after removing, 2 questions remain');

  r := public.add_backing(q4, tests.dev(1), '102.89.34.17');
  perform tests.eq(r ->> 'ok', 'true', 'after removing one, the device can back another');

  r := public.add_backing(q3, tests.dev(1), '102.89.34.17');
  perform tests.eq(r ->> 'reason', 'limit', 're-adding a removed name still respects the limit');

  r := public.remove_backing(q3, tests.dev(1));
  perform tests.eq(r ->> 'reason', 'not_backed', 'removing a name that is not there is reported');

  r := to_jsonb(public.my_backings(tests.dev(1), v_race));
  perform tests.eq(jsonb_array_length(r), 3, 'my_backings lists the device''s questions');

  r := public.add_backing(q1, tests.dev(2), '102.89.34.99', 'xx');
  perform tests.eq(r ->> 'ok', 'true', 'another device can back the same question');

  r := public.add_backing(q_review, tests.dev(3), '102.89.34.17');
  perform tests.eq(r ->> 'reason', 'not_open', 'names cannot be added to questions in review');

  r := public.add_backing(999999, tests.dev(3), '102.89.34.17');
  perform tests.eq(r ->> 'reason', 'not_open', 'unknown questions are refused');

  perform tests.raises(format('select public.add_backing(%s, %L, %L::inet)', q1, 'not-a-hash', '1.2.3.4'),
    '22023', 'malformed device tokens are refused');
  perform tests.as_postgres();

  -- States are stored as codes; unknown ones are dropped.
  select count(*) into v_n from public.backings where question_id = q1 and state_code = 'LA';
  perform tests.eq(v_n, 1, 'the state is stored as an upper-case code');
  select count(*) into v_n from public.backings
  where question_id = q1 and device_hash = decode(tests.dev(2), 'hex') and state_code is null;
  perform tests.eq(v_n, 1, 'an unknown state is dropped, the name still counts');

  -- Network hashes: same /24, same hash; different network or day, different hash.
  select network_hash into v_hash from public.backings
  where question_id = q1 and device_hash = decode(tests.dev(1), 'hex');
  perform tests.eq(octet_length(v_hash), 32, 'network hash is 32 bytes');
  perform tests.eq(v_hash, private.network_hash('102.89.34.200'), 'same /24 network, same hash');
  perform tests.ok(v_hash <> private.network_hash('102.89.35.17'), 'different network, different hash');
  perform tests.eq(private.network_hash('2c0f:f4c0:1234:5678::1'),
                   private.network_hash('2c0f:f4c0:1234:ffff::9'), 'same IPv6 /48, same hash');
  delete from private.network_salts;  -- what the daily rotation does to old salts
  perform tests.ok(v_hash <> private.network_hash('102.89.34.17'),
    'once the salt rotates, the same network hashes differently');

  -- Frozen questions: no new names, no removals.
  update public.questions set frozen_at = now() where id = q2;
  perform tests.as_service();
  r := public.add_backing(q2, tests.dev(5), '102.89.34.17');
  perform tests.eq(r ->> 'reason', 'frozen', 'no new names on a frozen question');
  r := public.remove_backing(q2, tests.dev(1));
  perform tests.eq(r ->> 'reason', 'frozen', 'names cannot be removed while frozen');
  perform tests.as_postgres();

  -- After handover, or once the race is locked, nothing changes.
  update public.races set handover_at = now() - interval '1 minute' where id = v_race;
  perform tests.as_service();
  r := public.add_backing(q1, tests.dev(6), '102.89.34.17');
  perform tests.eq(r ->> 'reason', 'closed', 'no names after handover');
  r := public.remove_backing(q1, tests.dev(1));
  perform tests.eq(r ->> 'reason', 'closed', 'no removals after handover');
  perform tests.as_postgres();
  update public.races set handover_at = now() + interval '1 day', status = 'locked' where id = v_race;
  perform tests.as_service();
  r := public.add_backing(q1, tests.dev(6), '102.89.34.17');
  perform tests.eq(r ->> 'reason', 'closed', 'no names once the race is locked');
  perform tests.as_postgres();

  -- Network limit (set low for the test).
  update public.races set status = 'open' where id = v_race;
  update private.settings set value = 2 where key = 'network_names_per_minute_block';
  perform tests.as_service();
  r := public.add_backing(q4, tests.dev(10), '41.58.7.1');
  perform tests.eq(r ->> 'ok', 'true', 'first name from a network');
  r := public.add_backing(q4, tests.dev(11), '41.58.7.2');
  perform tests.eq(r ->> 'ok', 'true', 'second name from the same network');
  r := public.add_backing(q4, tests.dev(12), '41.58.7.3');
  perform tests.eq(r ->> 'reason', 'busy', 'past the network limit, new names are refused');
  r := public.add_backing(q4, tests.dev(12), '41.58.8.3');
  perform tests.eq(r ->> 'ok', 'true', 'a different network is unaffected');
  perform tests.as_postgres();
end $$;

rollback;
