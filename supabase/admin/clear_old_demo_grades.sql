-- =====================================================================
-- Deletes every listing that was graded by the old built-in demo grader (before the live grading API),
-- with its bids, deals, penalties, grade and prices, so no demo result is ever shown again.
-- Run in Supabase → SQL Editor. It is one statement, so it either deletes everything or nothing.
-- To see first what will go, run only the SELECT at the bottom.
-- The photo files stay in Storage → grain-photos (delete them there if you like); nothing shows them any more.
-- =====================================================================
with demo as (
  select g.listing_id as id from public.grade_results g
  where g.flags ->> 'demo' = 'true' or g.model_version like 'demo%'
),
demo_deals as (
  select d.id from public.deals d where d.listing_id in (select id from demo)
),
del_penalties as (
  delete from public.penalties where deal_id in (select id from demo_deals) returning 1
),
del_deals as (
  delete from public.deals where id in (select id from demo_deals) returning 1
),
del_listings as (
  delete from public.listings where id in (select id from demo) returning 1   -- bids, grade, prices, photo rows go with it
)
select (select count(*) from del_listings)  as listings_deleted,
       (select count(*) from del_deals)     as deals_deleted,
       (select count(*) from del_penalties) as penalties_deleted;

-- Preview only (run this line alone to see what the statement above deletes):
-- select l.id, l.status, l.created_at, g.grade, g.model_version from public.listings l join public.grade_results g on g.listing_id = l.id where g.flags ->> 'demo' = 'true' or g.model_version like 'demo%';
