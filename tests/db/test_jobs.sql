-- Scheduled jobs: recounts, state breakdown, integrity alerts, salt rotation.
begin;

do $$
declare
  v_race bigint;
  q bigint;
  q_spike bigint;
  v_q public.questions;
  v_n integer;
begin
  v_race := tests.make_race();
  q := tests.make_question(v_race, 'How will you fix electricity supply?');
  q_spike := tests.make_question(v_race, 'How will you make healthcare affordable?');

  -- 5 active names (3 from Lagos, 2 without a state) and 2 removed ones.
  insert into public.backings (question_id, device_hash, network_hash, state_code)
  select q, extensions.digest('d' || g, 'sha256'), extensions.digest('n' || g, 'sha256'),
         case when g <= 3 then 'LA' end
  from generate_series(1, 5) g;
  insert into public.backings (question_id, device_hash, network_hash, removed_at, removed_reason)
  select q, extensions.digest('r' || g, 'sha256'), extensions.digest('n' || g, 'sha256'),
         now(), 'by_device'
  from generate_series(1, 2) g;

  perform tests.ok(private.refresh_counts() >= 1, 'the recount updates changed questions');
  select * into v_q from public.questions where id = q;
  perform tests.eq(v_q.backing_count, 5, 'removed names are not counted');
  perform tests.ok(v_q.count_updated_at is not null, 'the recount time is recorded');
  perform tests.eq(private.refresh_counts(), 0, 'a second run with nothing new changes nothing');

  perform private.refresh_state_counts();
  select backing_count into v_n from public.question_state_counts where question_id = q and state_code = 'LA';
  perform tests.eq(v_n, 3, 'names are counted per state where people said');
  select count(*) into v_n from public.question_state_counts where question_id = q;
  perform tests.eq(v_n, 1, 'names without a state are not listed under any state');

  -- A burst: 250 names in the last few minutes, 200 of them from one network.
  insert into public.backings (question_id, device_hash, network_hash, created_at)
  select q_spike, extensions.digest('s' || g, 'sha256'),
         case when g <= 200 then extensions.digest('one-network', 'sha256')
              else extensions.digest('n' || g, 'sha256') end,
         now() - (g % 5) * interval '1 minute'
  from generate_series(1, 250) g;

  perform tests.eq(private.integrity_scan(), 2, 'the scan raises a spike and a network burst alert');
  select count(*) into v_n from public.integrity_alerts where question_id = q_spike and kind = 'spike';
  perform tests.eq(v_n, 1, 'one spike alert');
  select count(*) into v_n from public.integrity_alerts
  where question_id = q_spike and kind = 'network_burst' and (details ->> 'top_network_share')::numeric = 0.8;
  perform tests.eq(v_n, 1, 'one network burst alert, with the network''s share');
  perform tests.eq(private.integrity_scan(), 0, 'no repeat alerts during the cooldown');
  select count(*) into v_n from public.integrity_alerts where question_id = q;
  perform tests.eq(v_n, 0, 'quiet questions raise no alerts');

  -- Salt rotation keeps today and yesterday only.
  insert into private.network_salts (day, salt) values
    (private.lagos_today() - 5, extensions.gen_random_bytes(32)),
    (private.lagos_today() - 1, extensions.gen_random_bytes(32));
  perform private.rotate_salts();
  select count(*) into v_n from private.network_salts where day < private.lagos_today() - 1;
  perform tests.eq(v_n, 0, 'old salts are deleted');
  select count(*) into v_n from private.network_salts where day = private.lagos_today();
  perform tests.eq(v_n, 1, 'today''s salt exists');
end $$;

rollback;
