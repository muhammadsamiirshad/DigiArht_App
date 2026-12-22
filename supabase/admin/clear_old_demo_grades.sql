-- =====================================================================
-- Deletes every listing that was graded by the old built-in demo grader (before the live grading API),
-- with its bids, deals, penalties, grade and prices, so no demo result is ever shown again.
-- Run in Supabase → SQL Editor. First run only the SELECT to see what will go; then run all of it.
-- The photo files stay in Storage → grain-photos (delete them there if you like); nothing shows them any more.
-- =====================================================================
select l.id, l.status, l.created_at, g.grade, g.model_version
from public.listings l join public.grade_results g on g.listing_id = l.id
where g.flags ->> 'demo' = 'true' or g.model_version like 'demo%';

begin;
create temporary table _demo_listings on commit drop as
  select g.listing_id as id from public.grade_results g
  where g.flags ->> 'demo' = 'true' or g.model_version like 'demo%';

delete from public.penalties where deal_id in (select id from public.deals where listing_id in (select id from _demo_listings));
delete from public.deals     where listing_id in (select id from _demo_listings);
delete from public.listings  where id in (select id from _demo_listings);   -- bids, grade, prices, photos rows go with it
commit;
