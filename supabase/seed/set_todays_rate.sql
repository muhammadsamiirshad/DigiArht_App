-- Today's Okara grade A rate (Rs per 40 kg), until the admin console is used (phase 2).
-- Change the two numbers, then press Run in Supabase -> SQL Editor. Run it again on each day you demo:
-- after 2 days without a new rate, estimates are marked "may be outdated".
insert into public.market_rates (market_id, rate_low, rate_high, rate_date, source_note)
select id, 2350, 2450, current_date, 'domain expert / market WhatsApp group'
from public.markets where name = 'Okara';

-- check
select rate_date, rate_low, rate_high, source_note from public.market_rates order by created_at desc limit 3;
