-- =====================================================================
-- DigiArht database, part 2: triggers and marketplace functions
-- Each change below runs in one transaction and locks the listing first
-- (DD-05, SEC-04). Lock order everywhere: listing -> deal.
-- Only the server may call the marketplace functions (grants in 0003).
-- =====================================================================

create or replace function public._fail(p_code text)
returns void language plpgsql as $$
begin raise exception '%', p_code using errcode = 'P0001'; end $$;

create or replace function public.tg_touch_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at := now(); return new; end $$;

-- ---------------------------------------------------------------------
-- Profiles
-- ---------------------------------------------------------------------
create or replace function public.tg_profiles_before_insert()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- administrator accounts are created by the project team only (UC-15)
  if new.role = 'admin' and coalesce(auth.role(), '') <> 'service_role'
     and current_user not in ('postgres', 'supabase_admin') then
    perform public._fail('ROLE_NOT_ALLOWED');
  end if;
  select u.phone into new.phone from auth.users u where u.id = new.id;
  new.verified := false; new.rating := 5.00; new.suspended_until := null;
  new.completed_deals := 0; new.failed_deals := 0;
  return new;
end $$;
create trigger profiles_before_insert before insert on public.profiles
for each row execute function public.tg_profiles_before_insert();
create trigger profiles_touch before update on public.profiles
for each row execute function public.tg_touch_updated_at();

-- ---------------------------------------------------------------------
-- Listings: rough location + the agents' projection (market_listings)
-- ---------------------------------------------------------------------
create or replace function public.tg_listings_before_write()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if tg_op = 'INSERT' or new.location is distinct from old.location then
    new.approx_location := public.approx_point(new.location);
  end if;
  new.updated_at := now();
  return new;
end $$;
create trigger listings_before_write before insert or update on public.listings
for each row execute function public.tg_listings_before_write();

create or replace function public.sync_market_listing(p_listing uuid)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare l public.listings; g public.grade_results; pe public.price_estimates; d text;
begin
  select * into l from public.listings where id = p_listing;
  if not found or l.status <> 'active' then
    delete from public.market_listings where listing_id = p_listing;
    return;
  end if;
  select * into g from public.grade_results where listing_id = p_listing;
  select * into pe from public.price_estimates where listing_id = p_listing order by created_at desc limit 1;
  select district into d from public.profiles where id = l.farmer_id;
  insert into public.market_listings as m (listing_id, quantity_kg, min_price, transport_terms, grade, quality_score,
      grade_flags, price_low, price_high, approx_location, approx_lat, approx_lng, district, highest_bid, bid_count, published_at)
  values (l.id, l.quantity_kg, l.min_price, l.transport_terms, g.grade, g.quality_score, g.flags,
          pe.price_low, pe.price_high, l.approx_location,
          extensions.st_y(l.approx_location::extensions.geometry), extensions.st_x(l.approx_location::extensions.geometry),
          d, l.highest_bid, l.bid_count, l.published_at)
  on conflict (listing_id) do update set
    quantity_kg = excluded.quantity_kg, min_price = excluded.min_price, transport_terms = excluded.transport_terms,
    grade = excluded.grade, quality_score = excluded.quality_score, grade_flags = excluded.grade_flags,
    price_low = excluded.price_low, price_high = excluded.price_high, approx_location = excluded.approx_location,
    approx_lat = excluded.approx_lat, approx_lng = excluded.approx_lng, district = excluded.district,
    highest_bid = excluded.highest_bid, bid_count = excluded.bid_count, published_at = excluded.published_at;
end $$;

create or replace function public.tg_listings_after_write()
returns trigger language plpgsql security definer set search_path = public as $$
begin perform public.sync_market_listing(new.id); return null; end $$;
create trigger listings_after_write after insert or update on public.listings
for each row execute function public.tg_listings_after_write();

-- The latest grade and price of the user's own listings (security_invoker: row-level security applies)
create view public.listing_overview with (security_invoker = true) as
select l.id, l.farmer_id, l.quantity_kg, l.min_price, l.transport_terms, l.location_label, l.notes, l.status,
       l.highest_bid, l.bid_count, l.created_at, l.published_at,
       g.grade, g.quality_score, g.flags as grade_flags, g.model_version as grade_model_version,
       pe.price_low, pe.price_high, pe.is_stale as price_is_stale, pe.created_at as priced_at
from public.listings l
left join public.grade_results g on g.listing_id = l.id
left join lateral (select * from public.price_estimates p where p.listing_id = l.id
                   order by p.created_at desc limit 1) pe on true;

-- ---------------------------------------------------------------------
-- Internal helpers
-- ---------------------------------------------------------------------
create or replace function public._recompute_highest(p_listing uuid)
returns void language sql security definer set search_path = public as $$
  update public.listings l set
    highest_bid = (select max(amount_per_40kg) from public.bids b where b.listing_id = l.id and b.status = 'active'),
    bid_count   = (select count(*) from public.bids b where b.listing_id = l.id and b.status = 'active')
  where l.id = p_listing;
$$;

-- Fig. 4.6: when a listing goes back to Active after a failed or expired deal, all earlier bids are closed,
-- so bidding starts again and no agent is held to an earlier offer.
create or replace function public._reopen_listing(p_listing uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.bids set status = 'closed' where listing_id = p_listing and status in ('active', 'accepted');
  update public.listings set status = 'active', highest_bid = null, bid_count = 0 where id = p_listing;
end $$;

create or replace function public._agent_penalised_until(p_agent uuid)
returns timestamptz language sql stable security definer set search_path = public as $$
  select max(suspended_until) from public.penalties where agent_id = p_agent;
$$;

-- ---------------------------------------------------------------------
-- Grading and price results (server only)
-- ---------------------------------------------------------------------
create or replace function public.save_grade_result(
  p_listing uuid, p_farmer uuid, p_model_version text, p_grade text, p_quality numeric,
  p_probabilities jsonb, p_flags jsonb, p_sample_predictions jsonb, p_images jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_l public.listings; img jsonb;
begin
  select * into v_l from public.listings where id = p_listing for update;
  if not found or v_l.farmer_id <> p_farmer then perform public._fail('LISTING_NOT_FOUND'); end if;
  if v_l.status <> 'draft' then perform public._fail('LISTING_NOT_DRAFT'); end if;
  if exists (select 1 from public.grade_results where listing_id = p_listing) then
    perform public._fail('ALREADY_GRADED');                 -- FR-11: one grade, never changed
  end if;
  for img in select * from jsonb_array_elements(p_images) loop
    insert into public.sample_images (listing_id, storage_path, captured_at, device_model)
    values (p_listing, img->>'path', nullif(img->>'captured_at', '')::timestamptz, img->>'device_model');
  end loop;
  insert into public.grade_results (listing_id, grade, quality_score, sample_predictions, probabilities, flags, model_version)
  values (p_listing, p_grade, p_quality, p_sample_predictions, p_probabilities, p_flags, p_model_version);
end $$;

create or replace function public.save_price_estimate(
  p_listing uuid, p_market uuid, p_rate uuid, p_low integer, p_high integer, p_factors jsonb,
  p_is_stale boolean, p_model_version text, p_result jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform 1 from public.listings where id = p_listing for update;
  if not found then perform public._fail('LISTING_NOT_FOUND'); end if;
  if not exists (select 1 from public.grade_results where listing_id = p_listing) then
    perform public._fail('LISTING_NOT_GRADED');
  end if;
  insert into public.price_estimates (listing_id, market_id, rate_id, price_low, price_high, factors, is_stale, model_version, result)
  values (p_listing, p_market, p_rate, p_low, p_high, p_factors, p_is_stale, p_model_version, p_result)
  returning id into v_id;
  perform public.sync_market_listing(p_listing);
  return v_id;
end $$;

create or replace function public.publish_listing(p_farmer uuid, p_listing uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_l public.listings;
begin
  select * into v_l from public.listings where id = p_listing for update;
  if not found or v_l.farmer_id <> p_farmer then perform public._fail('LISTING_NOT_FOUND'); end if;
  if v_l.status <> 'draft' then perform public._fail('LISTING_NOT_DRAFT'); end if;
  if not exists (select 1 from public.grade_results where listing_id = p_listing) then
    perform public._fail('LISTING_NOT_GRADED');             -- publish [graded] (Fig. 4.6)
  end if;
  update public.listings set status = 'active', published_at = now() where id = p_listing;
end $$;

-- ---------------------------------------------------------------------
-- UC-12 Place bid (FR-17, FR-21, FR-22, FR-26, SEC-04)
-- ---------------------------------------------------------------------
create or replace function public.place_bid(p_agent uuid, p_listing uuid, p_amount integer)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_l public.listings; v_p public.profiles; v_prev uuid; v_bid uuid;
begin
  select * into v_p from public.profiles where id = p_agent;
  if not found or v_p.role <> 'agent' then perform public._fail('NOT_AN_AGENT'); end if;
  if v_p.suspended_until > now() then perform public._fail('ACCOUNT_SUSPENDED'); end if;
  if not v_p.verified then perform public._fail('AGENT_NOT_VERIFIED'); end if;
  if public._agent_penalised_until(p_agent) > now() then perform public._fail('AGENT_PENALISED'); end if;

  select * into v_l from public.listings where id = p_listing for update;   -- one bid at a time per listing
  if not found then perform public._fail('LISTING_NOT_FOUND'); end if;
  if v_l.status <> 'active' then perform public._fail('LISTING_NOT_ACTIVE'); end if;
  if p_amount > public.setting_num('max_bid', 100000) then perform public._fail('BID_TOO_HIGH'); end if;
  if p_amount < v_l.min_price then perform public._fail('BID_BELOW_MINIMUM'); end if;
  if v_l.highest_bid is not null
     and p_amount < v_l.highest_bid + public.setting_num('min_bid_increment', 10) then
    perform public._fail('BID_NOT_HIGHER');
  end if;

  select agent_id into v_prev from public.bids where listing_id = p_listing and status = 'active'
  order by amount_per_40kg desc, placed_at asc limit 1;

  insert into public.bids (listing_id, agent_id, amount_per_40kg) values (p_listing, p_agent, p_amount)
  returning id into v_bid;
  perform public._recompute_highest(p_listing);

  perform public.notify(v_l.farmer_id, 'new_bid', jsonb_build_object('listing_id', p_listing, 'amount', p_amount));
  if v_prev is not null and v_prev <> p_agent then
    perform public.notify(v_prev, 'outbid', jsonb_build_object('listing_id', p_listing, 'amount', p_amount));
  end if;
  return jsonb_build_object('bid_id', v_bid, 'highest_bid', p_amount);
end $$;

-- ---------------------------------------------------------------------
-- UC-05 Accept bid (FR-15, FR-23, FR-24)
-- ---------------------------------------------------------------------
create or replace function public.accept_bid(p_farmer uuid, p_listing uuid, p_bid uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_l public.listings; v_b public.bids; v_a public.profiles; v_deal uuid; v_end timestamptz; r record;
begin
  select * into v_l from public.listings where id = p_listing for update;
  if not found or v_l.farmer_id <> p_farmer then perform public._fail('LISTING_NOT_FOUND'); end if;
  if v_l.status <> 'active' then perform public._fail('LISTING_NOT_ACTIVE'); end if;
  select * into v_b from public.bids where id = p_bid and listing_id = p_listing and status = 'active';
  if not found then perform public._fail('BID_NOT_FOUND'); end if;
  select * into v_a from public.profiles where id = v_b.agent_id;
  if v_a.suspended_until > now() or public._agent_penalised_until(v_b.agent_id) > now() then
    perform public._fail('AGENT_NOT_AVAILABLE');
  end if;

  v_end := now() + make_interval(hours => public.setting_num('fulfilment_window_hours', 48)::integer);
  update public.bids set status = 'accepted' where id = p_bid;
  update public.bids set status = 'closed' where listing_id = p_listing and status = 'active';
  insert into public.deals (bid_id, window_ends_at, listing_id, farmer_id, agent_id, price_per_40kg, quantity_kg)
  values (p_bid, v_end, p_listing, p_farmer, v_b.agent_id, v_b.amount_per_40kg, v_l.quantity_kg)
  returning id into v_deal;
  update public.listings set status = 'in_fulfilment' where id = p_listing;

  perform public.notify(v_b.agent_id, 'bid_accepted',
    jsonb_build_object('listing_id', p_listing, 'deal_id', v_deal, 'amount', v_b.amount_per_40kg));
  perform public.notify(p_farmer, 'deal_started',
    jsonb_build_object('listing_id', p_listing, 'deal_id', v_deal, 'amount', v_b.amount_per_40kg));
  for r in select distinct agent_id from public.bids where listing_id = p_listing and agent_id <> v_b.agent_id loop
    perform public.notify(r.agent_id, 'listing_closed', jsonb_build_object('listing_id', p_listing));
  end loop;
  return jsonb_build_object('deal_id', v_deal, 'window_ends_at', v_end);
end $$;

-- ---------------------------------------------------------------------
-- UC-07 Confirm deal completion (FR-25)
-- ---------------------------------------------------------------------
create or replace function public.confirm_deal(p_user uuid, p_deal uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_d public.deals; v_other uuid;
begin
  select * into v_d from public.deals where id = p_deal;
  if not found or p_user not in (v_d.farmer_id, v_d.agent_id) then perform public._fail('DEAL_NOT_FOUND'); end if;
  perform 1 from public.listings where id = v_d.listing_id for update;
  select * into v_d from public.deals where id = p_deal for update;
  if v_d.status <> 'in_fulfilment' then perform public._fail('DEAL_CLOSED'); end if;
  if v_d.window_ends_at < now() then perform public._fail('WINDOW_ENDED'); end if;

  if p_user = v_d.farmer_id then
    update public.deals set farmer_confirmed = true, farmer_confirmed_at = coalesce(farmer_confirmed_at, now()) where id = p_deal;
    v_other := v_d.agent_id;
  else
    update public.deals set agent_confirmed = true, agent_confirmed_at = coalesce(agent_confirmed_at, now()) where id = p_deal;
    v_other := v_d.farmer_id;
  end if;
  select * into v_d from public.deals where id = p_deal;

  if v_d.farmer_confirmed and v_d.agent_confirmed then
    update public.deals set status = 'completed', closed_at = now() where id = p_deal;
    update public.listings set status = 'completed' where id = v_d.listing_id;
    update public.profiles set completed_deals = completed_deals + 1,
           rating = least(5, rating + public.setting_num('rating_reward', 0.1))
    where id = v_d.agent_id;
    perform public.notify(v_d.farmer_id, 'deal_completed', jsonb_build_object('deal_id', p_deal, 'listing_id', v_d.listing_id));
    perform public.notify(v_d.agent_id,  'deal_completed', jsonb_build_object('deal_id', p_deal, 'listing_id', v_d.listing_id));
    return jsonb_build_object('status', 'completed');
  end if;
  perform public.notify(v_other, 'deal_confirmed_by_other', jsonb_build_object('deal_id', p_deal, 'listing_id', v_d.listing_id));
  return jsonb_build_object('status', 'in_fulfilment');
end $$;

-- ---------------------------------------------------------------------
-- UC-08 Report non-fulfilment (FR-26)
-- ---------------------------------------------------------------------
create or replace function public.report_non_fulfilment(p_farmer uuid, p_deal uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_d public.deals; v_until timestamptz;
begin
  select * into v_d from public.deals where id = p_deal;
  if not found or v_d.farmer_id <> p_farmer then perform public._fail('DEAL_NOT_FOUND'); end if;
  perform 1 from public.listings where id = v_d.listing_id for update;
  select * into v_d from public.deals where id = p_deal for update;
  if v_d.status <> 'in_fulfilment' then perform public._fail('DEAL_CLOSED'); end if;
  if v_d.window_ends_at < now() then perform public._fail('WINDOW_ENDED'); end if;
  if v_d.farmer_confirmed then perform public._fail('ALREADY_CONFIRMED'); end if;

  v_until := now() + make_interval(days => public.setting_num('penalty_days', 14)::integer);
  update public.deals set status = 'failed', report_reason = p_reason, closed_at = now(),
         disputed = agent_confirmed where id = p_deal;
  insert into public.penalties (agent_id, deal_id, reason, suspended_until)
  values (v_d.agent_id, p_deal, p_reason, v_until);
  update public.profiles set failed_deals = failed_deals + 1,
         rating = greatest(0, rating - public.setting_num('rating_penalty', 1.0))
  where id = v_d.agent_id;
  perform public._reopen_listing(v_d.listing_id);

  perform public.notify(v_d.agent_id, 'penalty', jsonb_build_object('deal_id', p_deal, 'listing_id', v_d.listing_id,
                        'until', v_until));
  perform public.notify(v_d.farmer_id, 'listing_reopened', jsonb_build_object('listing_id', v_d.listing_id));
  return jsonb_build_object('listing_status', 'active');
end $$;

-- ---------------------------------------------------------------------
-- FR-27, DD-07: scheduled task. Lock order listing -> deal.
-- ---------------------------------------------------------------------
create or replace function public.expire_deals()
returns integer language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_listing uuid; v_d public.deals; n integer := 0;
begin
  for v_id, v_listing in select id, listing_id from public.deals
                         where status = 'in_fulfilment' and window_ends_at < now() order by window_ends_at loop
    perform 1 from public.listings where id = v_listing for update;
    select * into v_d from public.deals where id = v_id for update;
    continue when v_d.status <> 'in_fulfilment' or v_d.window_ends_at >= now();
    update public.deals set status = 'expired', closed_at = now() where id = v_id;
    perform public._reopen_listing(v_listing);
    perform public.notify(v_d.farmer_id, 'deal_expired', jsonb_build_object('deal_id', v_id, 'listing_id', v_listing));
    perform public.notify(v_d.agent_id,  'deal_expired', jsonb_build_object('deal_id', v_id, 'listing_id', v_listing));
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------------------------------------------------------------------
-- UC-06 Withdraw listing (FR-16)
-- ---------------------------------------------------------------------
create or replace function public.withdraw_listing(p_farmer uuid, p_listing uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_l public.listings; r record;
begin
  select * into v_l from public.listings where id = p_listing for update;
  if not found or v_l.farmer_id <> p_farmer then perform public._fail('LISTING_NOT_FOUND'); end if;
  if v_l.status not in ('draft', 'active') then perform public._fail('LISTING_NOT_WITHDRAWABLE'); end if;
  for r in select distinct agent_id from public.bids where listing_id = p_listing and status = 'active' loop
    perform public.notify(r.agent_id, 'listing_closed', jsonb_build_object('listing_id', p_listing));
  end loop;
  update public.bids set status = 'closed' where listing_id = p_listing and status = 'active';
  update public.listings set status = 'withdrawn', highest_bid = null, bid_count = 0 where id = p_listing;
end $$;

-- ---------------------------------------------------------------------
-- UC-09 Submit verification (called by the agent's app after uploading to agent-docs/<uid>/...)
-- ---------------------------------------------------------------------
create or replace function public.submit_verification(p_business_name text, p_market_name text, p_paths text[])
returns uuid language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_p public.profiles; v_id uuid; p text;
begin
  select * into v_p from public.profiles where id = v_uid;
  if not found or v_p.role <> 'agent' then perform public._fail('NOT_AN_AGENT'); end if;
  if v_p.verified then perform public._fail('ALREADY_VERIFIED'); end if;
  if exists (select 1 from public.verification_submissions where agent_id = v_uid and status = 'pending') then
    perform public._fail('ALREADY_SUBMITTED');
  end if;
  if coalesce(cardinality(p_paths), 0) < 2 then perform public._fail('CNIC_REQUIRED'); end if;
  foreach p in array p_paths loop
    if split_part(p, '/', 1) <> v_uid::text then perform public._fail('BAD_DOCUMENT_PATH'); end if;
  end loop;
  if not exists (select 1 from unnest(p_paths) x where x like '%/cnic_front%')
     or not exists (select 1 from unnest(p_paths) x where x like '%/cnic_back%') then
    perform public._fail('CNIC_REQUIRED');
  end if;
  insert into public.verification_submissions (agent_id, document_paths, business_name, market_name)
  values (v_uid, p_paths, nullif(trim(p_business_name), ''), nullif(trim(p_market_name), ''))
  returning id into v_id;
  return v_id;
end $$;

-- UC-13 Review verification (FR-29, SEC-11)
create or replace function public.review_submission(p_admin uuid, p_submission uuid, p_approve boolean, p_note text)
returns text language plpgsql security definer set search_path = public as $$
declare v_s public.verification_submissions; v_status text;
begin
  if not exists (select 1 from public.profiles where id = p_admin and role = 'admin'
                 and not coalesce(suspended_until > now(), false)) then
    perform public._fail('NOT_ADMIN');
  end if;
  select * into v_s from public.verification_submissions where id = p_submission for update;
  if not found then perform public._fail('SUBMISSION_NOT_FOUND'); end if;
  if v_s.status <> 'pending' then perform public._fail('NOT_PENDING'); end if;
  v_status := case when p_approve then 'approved' else 'rejected' end;
  update public.verification_submissions set status = v_status, note = p_note, reviewed_by = p_admin, reviewed_at = now()
  where id = p_submission;
  if p_approve then
    update public.profiles set verified = true, business_name = coalesce(v_s.business_name, business_name),
           market_name = coalesce(v_s.market_name, market_name)
    where id = v_s.agent_id;
  end if;
  insert into public.admin_actions (admin_id, action, target_type, target_id, reason)
  values (p_admin, case when p_approve then 'approve_verification' else 'reject_verification' end,
          'verification_submission', p_submission, p_note);
  perform public.notify(v_s.agent_id, 'verification_' || v_status, jsonb_build_object('note', p_note));
  return v_status;
end $$;

-- UC-14 Suspend account (FR-30, SEC-11). p_until null = lift the suspension.
create or replace function public.suspend_account(p_admin uuid, p_user uuid, p_until timestamptz, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare r record; v_role public.user_role;
begin
  if not exists (select 1 from public.profiles where id = p_admin and role = 'admin'
                 and not coalesce(suspended_until > now(), false)) then
    perform public._fail('NOT_ADMIN');
  end if;
  if p_user = p_admin then perform public._fail('CANNOT_SUSPEND_SELF'); end if;
  select role into v_role from public.profiles where id = p_user;
  if not found then perform public._fail('USER_NOT_FOUND'); end if;
  if p_until is not null and p_until <= now() then perform public._fail('BAD_INPUT'); end if;
  update public.profiles set suspended_until = p_until, suspended_reason = case when p_until is null then null else p_reason end
  where id = p_user;
  if p_until is not null then
    -- a suspended farmer's open listings close; a suspended agent's open bids close
    for r in select id from public.listings where farmer_id = p_user and status = 'active' loop
      perform public.withdraw_listing(p_user, r.id);
    end loop;
    for r in select distinct listing_id from public.bids where agent_id = p_user and status = 'active' loop
      perform 1 from public.listings where id = r.listing_id for update;
      update public.bids set status = 'closed' where listing_id = r.listing_id and agent_id = p_user and status = 'active';
      perform public._recompute_highest(r.listing_id);
    end loop;
  end if;
  insert into public.admin_actions (admin_id, action, target_type, target_id, reason, details)
  values (p_admin, case when p_until is null then 'lift_suspension' else 'suspend_account' end, 'profile', p_user,
          p_reason, jsonb_build_object('until', p_until));
end $$;

-- Current market data entered by an administrator (FR-33)
create or replace function public.add_market_rate(p_admin uuid, p_market uuid, p_low integer, p_high integer,
                                                  p_date date, p_note text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not exists (select 1 from public.profiles where id = p_admin and role = 'admin'
                 and not coalesce(suspended_until > now(), false)) then
    perform public._fail('NOT_ADMIN');
  end if;
  if p_low <= 0 or p_high < p_low then perform public._fail('BAD_RATE'); end if;
  insert into public.market_rates (market_id, rate_low, rate_high, rate_date, source_note, entered_by)
  values (p_market, p_low, p_high, p_date, p_note, p_admin) returning id into v_id;
  insert into public.admin_actions (admin_id, action, target_type, target_id, details)
  values (p_admin, 'add_market_rate', 'market_rate', v_id, jsonb_build_object('low', p_low, 'high', p_high, 'date', p_date));
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- Reads for the app
-- ---------------------------------------------------------------------
-- Section 4.6.2: match a point to the nearest market that has a location
create or replace function public.nearest_market(p_lat double precision, p_lng double precision)
returns uuid language sql stable security definer set search_path = public, extensions as $$
  select id from public.markets where location is not null
  order by location <-> extensions.st_setsrid(extensions.st_makepoint(p_lng, p_lat), 4326)::extensions.geography
  limit 1;
$$;

-- UC-10: active listings near a point, filtered (FR-18, FR-19)
create or replace function public.nearby_listings(
  p_lat double precision, p_lng double precision, p_radius_km double precision,
  p_min_qty numeric default null, p_max_qty numeric default null, p_grades text[] default null)
returns table (listing_id uuid, quantity_kg numeric, min_price integer, transport_terms text,
               grade text, quality_score numeric, grade_flags jsonb, price_low integer, price_high integer,
               approx_lat double precision, approx_lng double precision, district text,
               highest_bid integer, bid_count integer, published_at timestamptz, distance_km double precision)
language sql stable security invoker set search_path = public, extensions as $$
  select m.listing_id, m.quantity_kg, m.min_price, m.transport_terms, m.grade, m.quality_score, m.grade_flags,
         m.price_low, m.price_high, m.approx_lat, m.approx_lng, m.district, m.highest_bid, m.bid_count, m.published_at,
         extensions.st_distance(m.approx_location,
           extensions.st_setsrid(extensions.st_makepoint(p_lng, p_lat), 4326)::extensions.geography) / 1000.0
  from public.market_listings m
  where extensions.st_dwithin(m.approx_location,
          extensions.st_setsrid(extensions.st_makepoint(p_lng, p_lat), 4326)::extensions.geography,
          least(greatest(p_radius_km, 1), 300) * 1000)
    and (p_min_qty is null or m.quantity_kg >= p_min_qty)
    and (p_max_qty is null or m.quantity_kg <= p_max_qty)
    and (p_grades is null or m.grade = any (p_grades))
  order by 16 asc
  limit 200;
$$;

-- FR-23: contact details only for the two sides of a deal
create or replace function public.deal_contacts(p_deal uuid)
returns jsonb language plpgsql stable security definer set search_path = public, extensions as $$
declare v_d public.deals; v_uid uuid := auth.uid(); f public.profiles; a public.profiles; l public.listings;
begin
  select * into v_d from public.deals where id = p_deal;
  if not found or v_uid not in (v_d.farmer_id, v_d.agent_id) then return null; end if;
  if v_d.status not in ('in_fulfilment', 'completed') then return null; end if;
  select * into f from public.profiles where id = v_d.farmer_id;
  select * into a from public.profiles where id = v_d.agent_id;
  select * into l from public.listings where id = v_d.listing_id;
  return jsonb_build_object(
    'farmer', jsonb_build_object('name', f.full_name, 'phone', f.phone, 'district', f.district,
                                 'lat', extensions.st_y(l.location::extensions.geometry),
                                 'lng', extensions.st_x(l.location::extensions.geometry),
                                 'location_label', l.location_label),
    'agent',  jsonb_build_object('name', a.full_name, 'phone', a.phone, 'business_name', a.business_name,
                                 'market_name', a.market_name, 'rating', a.rating),
    'transport_terms', l.transport_terms);
end $$;

-- FR-14 / FR-22: bids on the farmer's own listing, with each agent's track record but no name
create or replace function public.listing_bids(p_listing uuid)
returns table (bid_id uuid, amount_per_40kg integer, status text, placed_at timestamptz,
               agent_rating numeric, agent_completed integer, agent_failed integer, bidder_label text)
language sql stable security definer set search_path = public as $$
  select b.id, b.amount_per_40kg, b.status, b.placed_at, a.rating, a.completed_deals, a.failed_deals,
         'Agent ' || upper(substr(md5(b.agent_id::text || b.listing_id::text), 1, 4))
  from public.bids b
  join public.listings l on l.id = b.listing_id
  join public.profiles a on a.id = b.agent_id
  where b.listing_id = p_listing and l.farmer_id = auth.uid() and b.status in ('active', 'accepted')
  order by b.amount_per_40kg desc, b.placed_at asc;
$$;

-- The agent's own bids (navigation: My bids)
create or replace function public.my_bids()
returns table (bid_id uuid, listing_id uuid, amount_per_40kg integer, status text, placed_at timestamptz,
               is_highest boolean, listing_status public.listing_status, grade text, quantity_kg numeric)
language sql stable security definer set search_path = public as $$
  select b.id, b.listing_id, b.amount_per_40kg, b.status, b.placed_at,
         b.status = 'active' and b.amount_per_40kg = l.highest_bid, l.status, g.grade, l.quantity_kg
  from public.bids b join public.listings l on l.id = b.listing_id
  left join public.grade_results g on g.listing_id = l.id
  where b.agent_id = auth.uid()
  order by b.placed_at desc limit 200;
$$;

-- Latest current rate for the market (home screens)
create or replace function public.latest_market_rate()
returns table (id uuid, market text, rate_low integer, rate_high integer, rate_date date, days_old integer)
language sql stable security invoker set search_path = public as $$
  select r.id, m.name, r.rate_low, r.rate_high, r.rate_date, (current_date - r.rate_date)::integer
  from public.market_rates r join public.markets m on m.id = r.market_id
  order by r.rate_date desc, r.created_at desc limit 1;
$$;

-- The agent's own penalty / bidding status (FR-26)
create or replace function public.my_agent_status()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'verified', p.verified, 'rating', p.rating, 'completed_deals', p.completed_deals, 'failed_deals', p.failed_deals,
    'penalised_until', public._agent_penalised_until(p.id),
    'submission', (select jsonb_build_object('status', s.status, 'note', s.note, 'submitted_at', s.submitted_at)
                   from public.verification_submissions s where s.agent_id = p.id order by s.submitted_at desc limit 1))
  from public.profiles p where p.id = auth.uid() and p.role = 'agent';
$$;

-- ---------------------------------------------------------------------
-- PR-03 / DIR-05: what the retention task may delete (the server deletes the files, then calls the marks below)
-- ---------------------------------------------------------------------
create or replace function public.expired_sample_images()
returns table (id uuid, storage_path text) language sql stable security definer set search_path = public as $$
  select si.id, si.storage_path from public.sample_images si join public.listings l on l.id = si.listing_id
  where si.deleted_at is null and l.status in ('completed', 'withdrawn')
    and l.updated_at < now() - make_interval(days => public.setting_num('retention_days', 365)::integer)
  limit 500;
$$;

create or replace function public.expired_identity_documents()
returns table (id uuid, document_paths text[]) language sql stable security definer set search_path = public as $$
  select s.id, s.document_paths from public.verification_submissions s
  where s.documents_deleted_at is null and s.status <> 'pending'
    and s.reviewed_at < now() - make_interval(days => public.setting_num('retention_days', 365)::integer)
  limit 200;
$$;

-- SEC-11: administrator actions can only be added
create or replace function public.tg_admin_actions_append_only()
returns trigger language plpgsql as $$
begin perform public._fail('APPEND_ONLY'); return null; end $$;
create trigger admin_actions_append_only before update or delete on public.admin_actions
for each row execute function public.tg_admin_actions_append_only();

-- Wireframe (f) "Edit transport terms": while a listing is Active the farmer may change only the transport terms
-- and notes; quantity, price and location are fixed once published. (Runs as the caller, not as owner.)
create or replace function public.tg_listings_guard()
returns trigger language plpgsql as $$
begin
  if current_user = 'authenticated' and old.status <> 'draft' then
    if old.status <> 'active' or new.quantity_kg <> old.quantity_kg or new.min_price <> old.min_price
       or not extensions.st_equals(new.location::extensions.geometry, old.location::extensions.geometry)
       or new.location_label is distinct from old.location_label then
      perform public._fail('LISTING_LOCKED');
    end if;
  end if;
  return new;
end $$;
create trigger listings_guard before update on public.listings
for each row execute function public.tg_listings_guard();
