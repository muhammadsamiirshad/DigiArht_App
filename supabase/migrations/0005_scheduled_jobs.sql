-- =====================================================================
-- DigiArht database, part 5: scheduled job (DD-07, FR-27)
-- Supabase: Dashboard > Database > Extensions > enable pg_cron first,
-- or let this statement enable it.
-- =====================================================================
create extension if not exists pg_cron;

-- every 5 minutes: close deals whose time limit has passed and reopen their listings
select cron.schedule('digiarht-expire-deals', '*/5 * * * *', $$select public.expire_deals();$$);

-- To check:   select * from cron.job;   select * from cron.job_run_details order by start_time desc limit 10;
-- To remove:  select cron.unschedule('digiarht-expire-deals');
