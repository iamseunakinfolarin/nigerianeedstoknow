-- Scheduled jobs (Supabase Cron). Skipped by the local test runner, which calls the
-- job functions directly.

create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;

-- Counts: every 10 seconds. With 15-second caching and 20-second page refresh,
-- a new name shows everywhere in under a minute.
select cron.schedule('nwtk-refresh-counts', '10 seconds', $$select private.refresh_counts()$$);

-- Per-state breakdown and the integrity scan: every minute.
select cron.schedule('nwtk-refresh-state-counts', '* * * * *', $$select private.refresh_state_counts()$$);
select cron.schedule('nwtk-integrity-scan', '* * * * *', $$select private.integrity_scan()$$);

-- New network salt at midnight in Lagos (23:00 UTC; Nigeria has no daylight saving).
select cron.schedule('nwtk-rotate-salts', '0 23 * * *', $$select private.rotate_salts()$$);

-- Keep the job history small: the counts job alone runs 8,640 times a day.
select cron.schedule('nwtk-clean-cron-history', '30 3 * * *',
  $$delete from cron.job_run_details where end_time < now() - interval '3 days'$$);
