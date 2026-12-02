-- Scheduled jobs (run by Supabase Cron, see the cron_schedules migration).

-- Recount questions whose names changed since the last run. Adding a name only
-- inserts a row, so a popular question never queues writes on one hot row.
-- The 60-second overlap catches transactions that committed after the last run started.
create or replace function private.refresh_counts() returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_since timestamptz;
  v_updated integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('nwtk.refresh_counts')) then
    return 0;  -- another run is in progress
  end if;

  select s.last_run_at into v_since from private.job_state s where s.name = 'refresh_counts';
  v_since := coalesce(v_since, '-infinity'::timestamptz) - interval '60 seconds';

  with changed as (
    select b.question_id from public.backings b where b.created_at >= v_since
    union
    select b.question_id from public.backings b where b.removed_at >= v_since
  ), fresh as (
    select c.question_id,
           (select count(*) from public.backings b
            where b.question_id = c.question_id and b.removed_at is null)::integer as n
    from changed c
  )
  update public.questions q
  set backing_count = fresh.n, count_updated_at = v_now
  from fresh
  where q.id = fresh.question_id and q.backing_count is distinct from fresh.n;
  get diagnostics v_updated = row_count;

  insert into private.job_state (name, last_run_at) values ('refresh_counts', v_now)
  on conflict (name) do update set last_run_at = excluded.last_run_at;
  return v_updated;
end $$;

-- Refresh the per-state breakdown for questions with recent changes. Runs every minute.
create or replace function private.refresh_state_counts() returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_since timestamptz;
  v_ids bigint[];
begin
  if not pg_try_advisory_xact_lock(hashtext('nwtk.refresh_state_counts')) then
    return 0;
  end if;

  select s.last_run_at into v_since from private.job_state s where s.name = 'refresh_state_counts';
  v_since := coalesce(v_since, '-infinity'::timestamptz) - interval '60 seconds';

  select coalesce(array_agg(distinct x.question_id), '{}') into v_ids
  from (
    select b.question_id from public.backings b where b.created_at >= v_since
    union
    select b.question_id from public.backings b where b.removed_at >= v_since
  ) x;

  if cardinality(v_ids) > 0 then
    perform private.refresh_state_counts_for(v_ids);
  end if;

  insert into private.job_state (name, last_run_at) values ('refresh_state_counts', v_now)
  on conflict (name) do update set last_run_at = excluded.last_run_at;
  return cardinality(v_ids);
end $$;

-- Look for sudden spikes and bursts from one network. Runs every minute and raises
-- alerts for the team; it never changes counts or blocks names by itself.
create or replace function private.integrity_scan() returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_cooldown interval := make_interval(mins => private.setting('alert_cooldown_minutes')::integer);
  v_raised integer := 0;
  v_n integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('nwtk.integrity_scan')) then
    return 0;
  end if;

  -- Spike: the last 10 minutes far above the pace of the hour before.
  with recent as (
    select b.question_id,
           count(*) filter (where b.created_at > now() - interval '10 minutes') as last_10,
           count(*) filter (where b.created_at <= now() - interval '10 minutes') as prior_60
    from public.backings b
    where b.created_at > now() - interval '70 minutes'
    group by b.question_id
  )
  insert into public.integrity_alerts (question_id, kind, details)
  select r.question_id, 'spike',
         jsonb_build_object('names_last_10_min', r.last_10,
                            'names_previous_hour', r.prior_60)
  from recent r
  where r.last_10 >= private.setting('spike_min_names')
    and r.last_10 > private.setting('spike_multiplier') * greatest(r.prior_60 / 6.0, 20)
    and not exists (select 1 from public.integrity_alerts a
                    where a.question_id = r.question_id and a.kind = 'spike'
                      and a.created_at > now() - v_cooldown);
  get diagnostics v_n = row_count;
  v_raised := v_raised + v_n;

  -- Network burst: one network behind a large share of a question's recent names.
  with recent as (
    select b.question_id, b.network_hash, count(*) as n
    from public.backings b
    where b.created_at > now() - interval '15 minutes'
    group by b.question_id, b.network_hash
  ), per_question as (
    select r.question_id, sum(r.n) as total, max(r.n) as top_network
    from recent r
    group by r.question_id
  )
  insert into public.integrity_alerts (question_id, kind, details)
  select p.question_id, 'network_burst',
         jsonb_build_object('names_last_15_min', p.total,
                            'top_network_names', p.top_network,
                            'top_network_share', round(p.top_network / p.total, 3))
  from per_question p
  where p.total >= private.setting('burst_min_names')
    and p.top_network >= private.setting('burst_share') * p.total
    and not exists (select 1 from public.integrity_alerts a
                    where a.question_id = p.question_id and a.kind = 'network_burst'
                      and a.created_at > now() - v_cooldown);
  get diagnostics v_n = row_count;
  return v_raised + v_n;
end $$;

-- Daily at midnight in Lagos: make today's salt and delete salts older than yesterday.
create or replace function private.rotate_salts() returns void
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  perform private.current_salt();
  delete from private.network_salts where day < private.lagos_today() - 1;
end $$;
