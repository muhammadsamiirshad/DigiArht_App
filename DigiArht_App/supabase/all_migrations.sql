-- DigiArht: all database migrations in one file (0001-0006, 0008-0011; 0007 deliberately left out).
-- Before running: Database -> Extensions -> enable pg_cron. Then paste ALL of this into SQL Editor and Run once.
-- Already set up with an earlier file? Then run only the migrations you have not run yet.

-- ===================== migrations/0001_schema.sql =====================
-- =====================================================================
-- DigiArht database, part 1: tables (design document Fig. 4.17 / 4.18)
-- Run on Supabase in order: 0001 -> 0002 -> 0003 -> 0004 -> 0005
-- Table and column names follow the relational schema in Fig. 4.18.
-- Columns beyond the figure are marked "(added)" with the reason.
-- =====================================================================

create extension if not exists postgis with schema extensions;
create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------
-- Settings that can change without an app release (FR-24, NFR-10)
-- ---------------------------------------------------------------------
create table public.app_settings (
  key         text primary key,
  value       jsonb not null,
  description text,
  updated_at  timestamptz not null default now()
);

insert into public.app_settings (key, value, description) values
  ('fulfilment_window_hours', '48',  'FR-24: hours both sides have to complete a deal'),
  ('penalty_days',            '14',  'FR-26: days an agent cannot bid after a reported non-fulfilment'),
  ('rating_penalty',          '1.0', 'FR-26: rating points removed for a reported non-fulfilment'),
  ('rating_reward',           '0.1', 'Rating points added for a completed deal (maximum 5)'),
  ('photos_required',         '3',   'FR-08: handful photos the farmer takes per listing'),
  ('min_bid_increment',       '10',  'FR-21: a new bid must beat the highest bid by at least this (PKR per 40 kg)'),
  ('max_bid',                 '100000', 'Upper limit for a bid (PKR per 40 kg)'),
  ('approx_grid_deg',         '0.02','PR-02 / SEC-06: listing location shown to agents rounded to this grid (about 2 km)'),
  ('rate_stale_days',         '2',   'FR-33: a market rate older than this many days marks the estimate as based on older data'),
  ('retention_days',          '365', 'PR-03 / DIR-05: days photos and identity documents are kept after a listing or review is closed');

create or replace function public.setting_num(p_key text, p_default numeric)
returns numeric language sql stable as $$
  select coalesce((select (value #>> '{}')::numeric from public.app_settings where key = p_key), p_default);
$$;

-- ---------------------------------------------------------------------
-- Users (class diagram: User {abstract} -> Farmer, CommissionAgent, Administrator)
-- ---------------------------------------------------------------------
create type public.user_role as enum ('farmer', 'agent', 'admin');

create table public.profiles (
  id               uuid primary key references auth.users (id) on delete cascade,
  phone            text unique,                       -- copied from the verified sign-in (FR-01)
  role             public.user_role not null,          -- exactly one role (FR-02)
  full_name        text not null check (char_length(full_name) between 2 and 80),   -- (added) shown after a deal (FR-23)
  district         text check (district is null or char_length(district) <= 60),   -- (added)
  language         text not null default 'ur' check (language in ('ur', 'en')),     -- FR-03
  device_id        text unique,                       -- FR-04: one account per phone
  fcm_token        text,                              -- FR-28: push notifications
  verified         boolean not null default false,    -- FR-17: agent identity approved
  rating           numeric(3, 2) not null default 5.00 check (rating between 0 and 5),   -- FR-26
  completed_deals  integer not null default 0,        -- (added) track record shown to farmers
  failed_deals     integer not null default 0,        -- (added)
  business_name    text check (business_name is null or char_length(business_name) <= 100),   -- (added) agents
  market_name      text check (market_name is null or char_length(market_name) <= 100),       -- (added) agents
  suspended_until  timestamptz,                       -- FR-30 / UC-14
  suspended_reason text,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

-- FR-17, UC-09, UC-13
create table public.verification_submissions (
  id             uuid primary key default gen_random_uuid(),
  agent_id       uuid not null references public.profiles (id) on delete cascade,
  document_paths text[] not null check (cardinality(document_paths) between 2 and 6),  -- private bucket agent-docs
  business_name  text,
  market_name    text,
  status         text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  note           text check (note is null or char_length(note) <= 300),               -- administrator's note
  submitted_at   timestamptz not null default now(),
  reviewed_by    uuid references public.profiles (id),
  reviewed_at    timestamptz,
  documents_deleted_at timestamptz                                                    -- (added) PR-03 retention
);
create unique index one_pending_submission on public.verification_submissions (agent_id) where status = 'pending';

-- ---------------------------------------------------------------------
-- Markets and prices (Section 4.6.2)
-- ---------------------------------------------------------------------
create table public.markets (
  id       uuid primary key default gen_random_uuid(),
  name     text not null unique,
  district text,
  location extensions.geography(point, 4326)          -- needed for matching a listing to its nearest market
);
create index on public.markets using gist (location);

-- Stored price history (AMIS, DIR-04): loaded by supabase/seed/amis_market_prices.sql
create table public.market_prices (
  id             uuid primary key default gen_random_uuid(),
  market_id      uuid not null references public.markets (id),
  price_date     date not null,
  price_per_40kg numeric(10, 2) not null check (price_per_40kg > 0),
  source_url     text,
  retrieved_at   timestamptz,
  unique (market_id, price_date)
);

-- Current market data (VAR-12, FR-33): today's grade A rate at the market, entered by an administrator
-- from the market (domain expert / market contacts), because AMIS publishes monthly averages only.  (added)
create table public.market_rates (
  id          uuid primary key default gen_random_uuid(),
  market_id   uuid not null references public.markets (id),
  rate_low    integer not null check (rate_low > 0),
  rate_high   integer not null check (rate_high >= rate_low),
  rate_date   date not null,
  source_note text,
  entered_by  uuid references public.profiles (id),
  created_at  timestamptz not null default now()
);
create index on public.market_rates (market_id, rate_date desc, created_at desc);

-- ---------------------------------------------------------------------
-- Listings (state machine Fig. 4.6)
-- ---------------------------------------------------------------------
create type public.listing_status as enum ('draft', 'active', 'in_fulfilment', 'completed', 'withdrawn');

create table public.listings (
  id              uuid primary key default gen_random_uuid(),
  farmer_id       uuid not null references public.profiles (id),
  quantity_kg     numeric(10, 1) not null check (quantity_kg > 0 and quantity_kg <= 1000000),   -- FR-05
  min_price       integer not null check (min_price > 0 and min_price <= 100000),               -- FR-05, per 40 kg
  transport_terms text not null check (transport_terms in ('farmer_delivers', 'buyer_collects')),
  location        extensions.geography(point, 4326) not null,                                  -- FR-06
  status          public.listing_status not null default 'draft',
  created_at      timestamptz not null default now(),
  -- (added) helpers kept by the database functions, never by the app:
  approx_location extensions.geography(point, 4326),   -- PR-02: what agents see
  location_label  text check (location_label is null or char_length(location_label) <= 80),
  notes           text check (notes is null or char_length(notes) <= 300),
  highest_bid     integer,                             -- current highest amount (FR-22)
  bid_count       integer not null default 0,
  published_at    timestamptz,
  updated_at      timestamptz not null default now()
);
create index on public.listings (farmer_id, created_at desc);
create index on public.listings using gist (location);
create index on public.listings (status);

-- DIR-05, SEC-07
create table public.sample_images (
  id           uuid primary key default gen_random_uuid(),
  listing_id   uuid not null references public.listings (id) on delete cascade,
  storage_path text not null,                         -- bucket grain-photos
  captured_at  timestamptz,
  device_model text,                                  -- (added) SEC-07: phone details saved with each photo
  deleted_at   timestamptz                            -- (added) PR-03 retention
);
create index on public.sample_images (listing_id);

-- One grade per listing, written only by the server (FR-11). Weak entity: identified by its listing.
create table public.grade_results (
  listing_id         uuid primary key references public.listings (id) on delete cascade,
  grade              text not null check (grade in ('good', 'medium', 'moldy')),
  quality_score      numeric(3, 1) not null check (quality_score between 0 and 10),
  sample_predictions jsonb not null,                  -- result for each photo (DIR-03)
  probabilities      jsonb not null,                  -- (added) combined p-bar per grade (Eq. 4.1)
  flags              jsonb not null default '{}',     -- (added) low confidence, possible mold
  model_version      text not null,                   -- NFR-11
  created_at         timestamptz not null default now()
);

-- Every estimate is kept; the latest one is shown (Fig. 4.14 / NFR-11)
create table public.price_estimates (
  id            uuid primary key default gen_random_uuid(),
  listing_id    uuid not null references public.listings (id) on delete cascade,
  market_id     uuid references public.markets (id),
  price_low     integer,                              -- null = "below price_high" (grade C has no lower limit)
  price_high    integer,
  factors       jsonb not null,                       -- main reasons (FR-13, NFR-12)
  is_stale      boolean not null,                     -- FR-33
  model_version text not null,                        -- NFR-11, e.g. price-rules-v1+outlook-v1
  rate_id       uuid references public.market_rates (id),   -- (added) which current rate was used
  result        jsonb not null,                       -- (added) full answer sent to the app, incl. outlook
  created_at    timestamptz not null default now()
);
create index on public.price_estimates (listing_id, created_at desc);

-- What agents may see of an Active listing (SEC-05, SEC-06): no farmer, no exact location, no bidders.
-- Kept as a table (by the functions in 0002) rather than a view, so that it can stream live updates.
create table public.market_listings (
  listing_id      uuid primary key references public.listings (id) on delete cascade,
  quantity_kg     numeric(10, 1) not null,
  min_price       integer not null,
  transport_terms text not null,
  grade           text,
  quality_score   numeric(3, 1),
  grade_flags     jsonb,
  price_low       integer,
  price_high      integer,
  approx_location extensions.geography(point, 4326) not null,
  approx_lat      double precision not null,
  approx_lng      double precision not null,
  district        text,
  highest_bid     integer,
  bid_count       integer not null default 0,
  published_at    timestamptz
);
create index on public.market_listings using gist (approx_location);

-- ---------------------------------------------------------------------
-- Bids, deals, penalties
-- ---------------------------------------------------------------------
create table public.bids (
  id              uuid primary key default gen_random_uuid(),
  listing_id      uuid not null references public.listings (id) on delete cascade,
  agent_id        uuid not null references public.profiles (id),
  amount_per_40kg integer not null check (amount_per_40kg > 0),
  status          text not null default 'active' check (status in ('active', 'accepted', 'closed')),
  placed_at       timestamptz not null default now()
);
create index on public.bids (listing_id, amount_per_40kg desc);
create index on public.bids (agent_id, placed_at desc);
create unique index one_accepted_bid_per_listing on public.bids (listing_id) where status = 'accepted';

create type public.deal_status as enum ('in_fulfilment', 'completed', 'failed', 'expired');

create table public.deals (
  id                  uuid primary key default gen_random_uuid(),
  bid_id              uuid not null unique references public.bids (id),   -- one bid creates at most one deal
  window_ends_at      timestamptz not null,                                -- FR-24
  farmer_confirmed    boolean not null default false,                      -- FR-25
  agent_confirmed     boolean not null default false,
  status              public.deal_status not null default 'in_fulfilment',
  -- (added) copied from the bid / listing so each side can read its deals directly
  listing_id          uuid not null references public.listings (id),
  farmer_id           uuid not null references public.profiles (id),
  agent_id            uuid not null references public.profiles (id),
  price_per_40kg      integer not null,
  quantity_kg         numeric(10, 1) not null,
  farmer_confirmed_at timestamptz,
  agent_confirmed_at  timestamptz,
  report_reason       text,                                                -- UC-08
  disputed            boolean not null default false,                      -- agent confirmed, farmer reported
  closed_at           timestamptz,
  created_at          timestamptz not null default now()
);
create index on public.deals (farmer_id, created_at desc);
create index on public.deals (agent_id, created_at desc);

-- FR-26: at most one penalty per deal
create table public.penalties (
  id              uuid primary key default gen_random_uuid(),
  agent_id        uuid not null references public.profiles (id),
  deal_id         uuid not null unique references public.deals (id),
  reason          text,
  suspended_until timestamptz not null,
  created_at      timestamptz not null default now()
);
create index on public.penalties (agent_id, suspended_until desc);

-- ---------------------------------------------------------------------
-- Notifications outbox (FR-28) (added): written in the same transaction as the change,
-- pushed to FCM by the server, and shown as the in-app inbox.
-- ---------------------------------------------------------------------
create table public.notifications (
  id            bigint generated always as identity primary key,
  user_id       uuid not null references public.profiles (id) on delete cascade,
  kind          text not null,
  data          jsonb not null default '{}',
  created_at    timestamptz not null default now(),
  read_at       timestamptz,
  pushed_at     timestamptz,
  push_attempts smallint not null default 0
);
create index on public.notifications (user_id, created_at desc);
create index notifications_unpushed on public.notifications (id) where pushed_at is null;

-- ---------------------------------------------------------------------
-- Administrator actions (SEC-11). Rows can only be added.
-- ---------------------------------------------------------------------
create table public.admin_actions (
  id          bigint generated always as identity primary key,
  admin_id    uuid not null references public.profiles (id),
  action      text not null,
  target_type text,
  target_id   uuid,
  reason      text,
  details     jsonb not null default '{}',
  created_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------
create or replace function public.is_suspended(p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select suspended_until > now() from public.profiles where id = p_user), false);
$$;

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles
                 where id = auth.uid() and role = 'admin' and not coalesce(suspended_until > now(), false));
$$;

create or replace function public.my_role()
returns public.user_role language sql stable security definer set search_path = public as $$
  select role from public.profiles where id = auth.uid() and not coalesce(suspended_until > now(), false);
$$;

create or replace function public.approx_point(p extensions.geography)
returns extensions.geography language sql stable set search_path = public, extensions as $$
  select extensions.st_setsrid(extensions.st_makepoint(
           (round(extensions.st_x(p::extensions.geometry)::numeric / g) * g)::float8,
           (round(extensions.st_y(p::extensions.geometry)::numeric / g) * g)::float8), 4326)::extensions.geography
  from (select public.setting_num('approx_grid_deg', 0.02) as g) s;
$$;

create or replace function public.notify(p_user uuid, p_kind text, p_data jsonb)
returns void language sql security definer set search_path = public as $$
  insert into public.notifications (user_id, kind, data) values (p_user, p_kind, coalesce(p_data, '{}'));
$$;

-- The grain market used for pricing. The project covers Okara only; the location is the Okara grain market.
insert into public.markets (name, district, location) values
  ('Okara', 'Okara', extensions.st_setsrid(extensions.st_makepoint(73.4534, 30.8138), 4326)::extensions.geography);

-- ===================== migrations/0002_functions.sql =====================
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

-- ===================== migrations/0003_security.sql =====================
-- =====================================================================
-- DigiArht database, part 3: access rules (SEC-01, NFR-08, Section 4.5.1)
-- The app (role "authenticated") gets the smallest rights it needs. Every marketplace change
-- goes through the server, which calls the functions in 0002 with the owner connection.
-- =====================================================================

revoke all on all tables    in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke execute on all functions in schema public from public, anon, authenticated;
alter default privileges in schema public revoke execute on functions from public;
alter default privileges in schema public revoke all on tables from anon, authenticated;

-- Functions the app may call (rpc) or that row-level policies and triggers use
grant execute on function public.is_admin()                                       to authenticated;
grant execute on function public.my_role()                                        to authenticated;
grant execute on function public.is_suspended(uuid)                               to authenticated;
grant execute on function public.setting_num(text, numeric)                       to authenticated;
grant execute on function public.approx_point(extensions.geography)               to authenticated;
grant execute on function public._fail(text)                                      to authenticated;
grant execute on function public.nearby_listings(double precision, double precision, double precision, numeric, numeric, text[]) to authenticated;
grant execute on function public.deal_contacts(uuid)                              to authenticated;
grant execute on function public.listing_bids(uuid)                               to authenticated;
grant execute on function public.my_bids()                                        to authenticated;
grant execute on function public.my_agent_status()                                to authenticated;
grant execute on function public.latest_market_rate()                             to authenticated;
grant execute on function public.submit_verification(text, text, text[])          to authenticated;

-- The server's service role: everything
grant execute on all functions in schema public to service_role;
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;

alter table public.app_settings             enable row level security;
alter table public.profiles                 enable row level security;
alter table public.verification_submissions enable row level security;
alter table public.markets                  enable row level security;
alter table public.market_prices            enable row level security;
alter table public.market_rates             enable row level security;
alter table public.listings                 enable row level security;
alter table public.sample_images            enable row level security;
alter table public.grade_results            enable row level security;
alter table public.price_estimates          enable row level security;
alter table public.market_listings          enable row level security;
alter table public.bids                     enable row level security;
alter table public.deals                    enable row level security;
alter table public.penalties                enable row level security;
alter table public.notifications            enable row level security;
alter table public.admin_actions            enable row level security;

-- reference data: readable by every signed-in user
grant select on public.app_settings, public.markets, public.market_prices, public.market_rates to authenticated;
create policy settings_read on public.app_settings  for select to authenticated using (true);
create policy markets_read  on public.markets       for select to authenticated using (true);
create policy prices_read   on public.market_prices for select to authenticated using (true);
create policy rates_read    on public.market_rates  for select to authenticated using (true);

-- profiles: own row (admins: all). Role, phone, verification, rating and suspension are never set by the app.
grant select on public.profiles to authenticated;
grant insert (id, role, full_name, district, language, device_id) on public.profiles to authenticated;
grant update (full_name, district, language, fcm_token) on public.profiles to authenticated;
create policy profiles_read on public.profiles for select to authenticated
  using (id = (select auth.uid()) or (select public.is_admin()));
create policy profiles_insert on public.profiles for insert to authenticated
  with check (id = (select auth.uid()) and role in ('farmer', 'agent'));
create policy profiles_update on public.profiles for update to authenticated
  using (id = (select auth.uid()) and not (select public.is_suspended(auth.uid())))
  with check (id = (select auth.uid()));

-- verification submissions: the agent's own; admins all. Inserted only through submit_verification().
grant select on public.verification_submissions to authenticated;
create policy submissions_read on public.verification_submissions for select to authenticated
  using (agent_id = (select auth.uid()) or (select public.is_admin()));

-- listings: the farmer's own rows (admins: all)
grant select on public.listings to authenticated;
grant insert (farmer_id, quantity_kg, min_price, transport_terms, location, location_label, notes) on public.listings to authenticated;
grant update (quantity_kg, min_price, transport_terms, location, location_label, notes) on public.listings to authenticated;
grant delete on public.listings to authenticated;
create policy listings_read on public.listings for select to authenticated
  using (farmer_id = (select auth.uid()) or (select public.is_admin()));
create policy listings_insert on public.listings for insert to authenticated
  with check (farmer_id = (select auth.uid()) and (select public.my_role()) = 'farmer' and status = 'draft');
create policy listings_update on public.listings for update to authenticated
  using (farmer_id = (select auth.uid()) and status in ('draft', 'active') and (select public.my_role()) = 'farmer')
  with check (farmer_id = (select auth.uid()));
create policy listings_delete on public.listings for delete to authenticated
  using (farmer_id = (select auth.uid()) and status = 'draft'
         and not exists (select 1 from public.grade_results g where g.listing_id = listings.id));

grant select on public.listing_overview to authenticated;

-- grain photos, grades, estimates: the listing's farmer (admins: all). Written only by the server (FR-11).
grant select on public.sample_images, public.grade_results, public.price_estimates to authenticated;
create policy samples_read on public.sample_images for select to authenticated
  using (exists (select 1 from public.listings l where l.id = listing_id and l.farmer_id = (select auth.uid()))
         or (select public.is_admin()));
create policy grades_read on public.grade_results for select to authenticated
  using (exists (select 1 from public.listings l where l.id = listing_id and l.farmer_id = (select auth.uid()))
         or (select public.is_admin()));
create policy estimates_read on public.price_estimates for select to authenticated
  using (exists (select 1 from public.listings l where l.id = listing_id and l.farmer_id = (select auth.uid()))
         or (select public.is_admin()));

-- agents' limited view of active listings (FR-22, PR-02): any signed-in user who is not suspended
grant select on public.market_listings to authenticated;
create policy market_read on public.market_listings for select to authenticated
  using ((select public.my_role()) is not null);

-- bids: the agent's own; the farmer's listing's bids; nobody inserts directly (SEC-04)
grant select on public.bids to authenticated;
create policy bids_read on public.bids for select to authenticated
  using (agent_id = (select auth.uid())
         or exists (select 1 from public.listings l where l.id = listing_id and l.farmer_id = (select auth.uid()))
         or (select public.is_admin()));

-- deals: the two sides; penalties: the agent concerned; admins all
grant select on public.deals, public.penalties to authenticated;
create policy deals_read on public.deals for select to authenticated
  using (farmer_id = (select auth.uid()) or agent_id = (select auth.uid()) or (select public.is_admin()));
create policy penalties_read on public.penalties for select to authenticated
  using (agent_id = (select auth.uid()) or (select public.is_admin()));

-- notifications: own; the app may only mark them read
grant select on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;
create policy notifications_read on public.notifications for select to authenticated
  using (user_id = (select auth.uid()));
create policy notifications_mark_read on public.notifications for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- administrator log: admins read; nobody changes or deletes (trigger in 0002)
grant select on public.admin_actions to authenticated;
create policy admin_actions_read on public.admin_actions for select to authenticated
  using ((select public.is_admin()));

-- ===================== migrations/0004_storage_realtime.sql =====================
-- =====================================================================
-- DigiArht database, part 4: private file storage and live updates (Supabase-specific)
-- =====================================================================
insert into storage.buckets (id, name, public) values
  ('grain-photos', 'grain-photos', false),
  ('agent-docs',   'agent-docs',   false)
on conflict (id) do nothing;

-- Grain photos are written by the server only; the farmer reads own: <farmer_id>/<listing_id>/<n>.jpg
create policy "grain photos: farmer reads own" on storage.objects for select to authenticated
  using (bucket_id = 'grain-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);

-- Identity documents (FR-17, PR-03, SEC-08): the agent uploads into own folder; admins read via short-lived links
create policy "agent docs: agent uploads own" on storage.objects for insert to authenticated
  with check (bucket_id = 'agent-docs' and (storage.foldername(name))[1] = (select auth.uid())::text
              and (select public.my_role()) = 'agent');
create policy "agent docs: agent reads own" on storage.objects for select to authenticated
  using (bucket_id = 'agent-docs' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy "agent docs: admin reads" on storage.objects for select to authenticated
  using (bucket_id = 'agent-docs' and (select public.is_admin()));

-- Live updates (FR-14, NFR-03). Row-level security still decides who receives what.
alter publication supabase_realtime add table public.bids;
alter publication supabase_realtime add table public.market_listings;
alter publication supabase_realtime add table public.listings;
alter publication supabase_realtime add table public.deals;
alter publication supabase_realtime add table public.notifications;
alter publication supabase_realtime add table public.verification_submissions;

-- ===================== migrations/0005_scheduled_jobs.sql =====================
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

-- ===================== migrations/0006_server_rpc.sql =====================
-- =====================================================================
-- DigiArht 0006: the server's reads as functions, so the server can reach the database over HTTPS
-- (Supabase's REST endpoint, /rest/v1/rpc/...) as well as over a direct PostgreSQL connection.
--
-- Why: the grading server runs on a Hugging Face Space, which allows outgoing connections only on
-- ports 80, 443 and 8080. PostgreSQL's port 5432 / 6543 is blocked there; HTTPS on 443 is not.
-- Every function here is for the server only (service_role). The apps cannot call them.
-- =====================================================================

-- The signed-in user's role, language and suspension (SEC-02)
create or replace function public.srv_user(p_user uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('role', role::text, 'language', language,
                            'suspended', coalesce(suspended_until > now(), false))
  from public.profiles where id = p_user;
$$;

-- All rules from app_settings, as one object (NFR-10)
create or replace function public.srv_settings()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) from public.app_settings;
$$;

-- A listing as the farmer-side endpoints need it
create or replace function public.srv_listing(p_listing uuid)
returns jsonb language sql stable security definer set search_path = public, extensions as $$
  select jsonb_build_object(
    'id', l.id, 'farmer_id', l.farmer_id, 'status', l.status::text,
    'lat', extensions.st_y(l.location::extensions.geometry), 'lng', extensions.st_x(l.location::extensions.geometry),
    'graded', exists (select 1 from public.grade_results g where g.listing_id = l.id))
  from public.listings l where l.id = p_listing;
$$;

-- What the price service needs for a place (UC-04, FR-33): the nearest market, its latest rate,
-- or, if no rate was ever entered, its last stored AMIS price
create or replace function public.srv_market_inputs(p_lat double precision, p_lng double precision)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_market uuid := case when p_lat is null or p_lng is null then null else public.nearest_market(p_lat, p_lng) end;
        v_name text; v_rate jsonb; v_stored jsonb;
begin
  if v_market is null then
    select id into v_market from public.markets where name = 'Okara';
  end if;
  if v_market is null then
    return jsonb_build_object('market', null, 'rate', null, 'stored', null,
                              'stale_days', public.setting_num('rate_stale_days', 2));
  end if;
  select name into v_name from public.markets where id = v_market;
  select jsonb_build_object('id', id, 'rate_low', rate_low, 'rate_high', rate_high, 'rate_date', rate_date)
    into v_rate from public.market_rates where market_id = v_market
    order by rate_date desc, created_at desc limit 1;
  if v_rate is null then
    select jsonb_build_object('price_per_40kg', price_per_40kg, 'price_date', price_date)
      into v_stored from public.market_prices where market_id = v_market order by price_date desc limit 1;
  end if;
  return jsonb_build_object('market', jsonb_build_object('id', v_market, 'name', v_name), 'rate', v_rate,
                            'stored', v_stored, 'stale_days', public.setting_num('rate_stale_days', 2));
end $$;

-- The saved grade of a listing (its probabilities), for the price call
create or replace function public.srv_grade_probabilities(p_listing uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select probabilities from public.grade_results where listing_id = p_listing;
$$;

-- Paths of a listing's photos, if this user may see them (farmer; agents while Active; the deal's agent; admin)
create or replace function public.srv_photo_paths(p_user uuid, p_listing uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_l public.listings; v_role text;
begin
  select * into v_l from public.listings where id = p_listing;
  if not found then perform public._fail('LISTING_NOT_FOUND'); end if;
  select role::text into v_role from public.profiles where id = p_user;
  if not (v_l.farmer_id = p_user or (v_l.status = 'active' and v_role = 'agent') or v_role = 'admin'
          or exists (select 1 from public.deals d where d.listing_id = v_l.id and d.agent_id = p_user
                     and d.status in ('in_fulfilment', 'completed'))) then
    perform public._fail('LISTING_NOT_FOUND');
  end if;
  return coalesce((select jsonb_agg(storage_path order by storage_path) from public.sample_images
                   where listing_id = p_listing and deleted_at is null), '[]'::jsonb);
end $$;

-- The point used for the transport estimate (FR-20): rough location before a deal (PR-02), exact after
create or replace function public.srv_transport_point(p_user uuid, p_listing uuid)
returns jsonb language plpgsql stable security definer set search_path = public, extensions as $$
declare v_l public.listings; v_party boolean; v_g extensions.geometry;
begin
  select * into v_l from public.listings where id = p_listing;
  if not found then perform public._fail('LISTING_NOT_FOUND'); end if;
  v_party := exists (select 1 from public.deals d where d.listing_id = v_l.id and d.agent_id = p_user
                     and d.status in ('in_fulfilment', 'completed'));
  if not (v_l.status = 'active' or v_l.farmer_id = p_user or v_party) then
    perform public._fail('LISTING_NOT_FOUND');
  end if;
  v_g := (case when v_party or v_l.farmer_id = p_user then v_l.location else v_l.approx_location end)::extensions.geometry;
  return jsonb_build_object('lat', extensions.st_y(v_g), 'lng', extensions.st_x(v_g));
end $$;

-- An agent's identity documents for the administrator (SEC-08)
create or replace function public.srv_submission_documents(p_submission uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_s public.verification_submissions;
begin
  select * into v_s from public.verification_submissions where id = p_submission;
  if not found then perform public._fail('SUBMISSION_NOT_FOUND'); end if;
  return jsonb_build_object('paths', to_jsonb(v_s.document_paths), 'deleted', v_s.documents_deleted_at is not null);
end $$;

create or replace function public.srv_market_id(p_name text)
returns uuid language sql stable security definer set search_path = public as $$
  select id from public.markets where name = p_name;
$$;

-- An administrator changes a rule; logged (NFR-10, SEC-11)
create or replace function public.srv_set_setting(p_admin uuid, p_key text, p_value jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.profiles where id = p_admin and role = 'admin') then
    perform public._fail('NOT_ADMIN');
  end if;
  update public.app_settings set value = p_value, updated_at = now() where key = p_key;
  if not found then perform public._fail('BAD_INPUT'); end if;
  insert into public.admin_actions (admin_id, action, target_type, details)
  values (p_admin, 'change_setting', 'app_setting', jsonb_build_object('key', p_key, 'value', p_value));
end $$;

-- Notifications to push (FR-28): takes up to p_limit unsent rows and marks them sent in the same step,
-- so two server processes never send the same one. A failed send is put back with srv_push_failed.
create or replace function public.srv_take_notifications(p_limit integer)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  with picked as (
    select n.id from public.notifications n
    where n.pushed_at is null and n.push_attempts < 5
    order by n.id limit p_limit for update skip locked
  ), marked as (
    update public.notifications n set pushed_at = now() from picked where n.id = picked.id
    returning n.id, n.user_id, n.kind, n.data
  )
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'user_id', m.user_id, 'kind', m.kind, 'data', m.data,
                                               'language', p.language, 'fcm_token', p.fcm_token) order by m.id), '[]')
    into v from marked m join public.profiles p on p.id = m.user_id;
  return v;
end $$;

create or replace function public.srv_push_failed(p_id bigint)
returns void language sql security definer set search_path = public as $$
  update public.notifications set pushed_at = null, push_attempts = push_attempts + 1 where id = p_id;
$$;

create or replace function public.srv_clear_push_token(p_user uuid)
returns void language sql security definer set search_path = public as $$
  update public.profiles set fcm_token = null where id = p_user;
$$;

-- Retention (PR-03): files to delete, then mark them deleted
create or replace function public.srv_expired_files()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'images', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'path', storage_path)) from public.expired_sample_images()), '[]'),
    'documents', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'paths', to_jsonb(document_paths)))
                           from public.expired_identity_documents()), '[]'));
$$;

create or replace function public.srv_mark_files_deleted(p_images jsonb, p_documents jsonb)
returns void language sql security definer set search_path = public as $$
  update public.sample_images set deleted_at = now()
  where id in (select (jsonb_array_elements_text(coalesce(p_images, '[]')))::uuid);
  update public.verification_submissions set documents_deleted_at = now()
  where id in (select (jsonb_array_elements_text(coalesce(p_documents, '[]')))::uuid);
$$;

-- server only
do $$
declare f text;
begin
  foreach f in array array[
    'srv_user(uuid)', 'srv_settings()', 'srv_listing(uuid)', 'srv_market_inputs(double precision, double precision)',
    'srv_grade_probabilities(uuid)', 'srv_photo_paths(uuid, uuid)', 'srv_transport_point(uuid, uuid)',
    'srv_submission_documents(uuid)', 'srv_market_id(text)', 'srv_set_setting(uuid, text, jsonb)',
    'srv_take_notifications(integer)', 'srv_push_failed(bigint)', 'srv_clear_push_token(uuid)',
    'srv_expired_files()', 'srv_mark_files_deleted(jsonb, jsonb)']
  loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;

-- ===================== migrations/0008_app_rpc.sql =====================
-- =====================================================================
-- DigiArht 0008: the app works with Supabase alone (no application server yet).
--
-- Every marketplace and administrator action from 0002 gets a wrapper that the signed-in app can call
-- (supabase.rpc). Each wrapper takes the caller from auth.uid(), never from the request, and then calls the
-- same checked, locking function as before, so the rules (FR-15..FR-30, SEC-04, SEC-11) are unchanged.
-- The grade and the price estimate are written by the app through checked wrappers: one grade per
-- listing that can never be changed (FR-11).
--
-- What this phase cannot guarantee: with no server between the phone and the database, a modified copy of
-- the app could send a made-up grade for its own listing. When the grading server is added, revoke
-- app_save_grade from authenticated (last lines of this file) and let the server write grades again.
-- =====================================================================

create or replace function public._me()
returns uuid language plpgsql stable security definer set search_path = public as $$
declare v uuid := auth.uid();
begin
  if v is null then perform public._fail('UNAUTHENTICATED'); end if;
  if exists (select 1 from public.profiles where id = v and coalesce(suspended_until > now(), false)) then
    perform public._fail('ACCOUNT_SUSPENDED');
  end if;
  return v;
end $$;

-- ---------------------------------------------------------------- farmer: grade, price, publish, withdraw, accept
create or replace function public.app_save_grade(
  p_listing uuid, p_model_version text, p_grade text, p_quality numeric,
  p_probabilities jsonb, p_flags jsonb, p_sample_predictions jsonb, p_images jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_me uuid := public._me(); img jsonb; v_prefix text;
begin
  if p_grade not in ('good', 'medium', 'moldy') or p_quality < 0 or p_quality > 10
     or coalesce(length(p_model_version), 0) not between 1 and 80
     or jsonb_typeof(p_images) <> 'array' or jsonb_array_length(p_images) not between 1 and 6 then
    perform public._fail('BAD_INPUT');
  end if;
  v_prefix := v_me::text || '/' || p_listing::text || '/';
  for img in select * from jsonb_array_elements(p_images) loop
    if left(img->>'path', length(v_prefix)) <> v_prefix then perform public._fail('BAD_INPUT'); end if;
  end loop;
  perform public.save_grade_result(p_listing, v_me, p_model_version, p_grade, p_quality, p_probabilities,
                                   p_flags, p_sample_predictions, p_images);
end $$;

create or replace function public.app_save_price_estimate(
  p_listing uuid, p_market uuid, p_rate uuid, p_low integer, p_high integer, p_factors jsonb,
  p_is_stale boolean, p_model_version text, p_result jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_me uuid := public._me();
begin
  if not exists (select 1 from public.listings where id = p_listing and farmer_id = v_me
                 and status in ('draft', 'active')) then
    perform public._fail('LISTING_NOT_FOUND');
  end if;
  if p_high is null or p_high <= 0 or (p_low is not null and (p_low <= 0 or p_low > p_high)) then
    perform public._fail('BAD_INPUT');
  end if;
  return public.save_price_estimate(p_listing, p_market, p_rate, p_low, p_high, p_factors, p_is_stale,
                                    p_model_version, p_result);
end $$;

create or replace function public.app_publish_listing(p_listing uuid)
returns void language sql security definer set search_path = public as $$
  select public.publish_listing(public._me(), p_listing);
$$;

create or replace function public.app_withdraw_listing(p_listing uuid)
returns void language sql security definer set search_path = public as $$
  select public.withdraw_listing(public._me(), p_listing);
$$;

create or replace function public.app_accept_bid(p_listing uuid, p_bid uuid)
returns jsonb language sql security definer set search_path = public as $$
  select public.accept_bid(public._me(), p_listing, p_bid);
$$;

-- ---------------------------------------------------------------- agent: bid; both: confirm; farmer: report
create or replace function public.app_place_bid(p_listing uuid, p_amount integer)
returns jsonb language sql security definer set search_path = public as $$
  select public.place_bid(public._me(), p_listing, p_amount);
$$;

create or replace function public.app_confirm_deal(p_deal uuid)
returns jsonb language sql security definer set search_path = public as $$
  select public.confirm_deal(public._me(), p_deal);
$$;

create or replace function public.app_report_non_fulfilment(p_deal uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if length(trim(coalesce(p_reason, ''))) not between 3 and 300 then perform public._fail('BAD_INPUT'); end if;
  return public.report_non_fulfilment(public._me(), p_deal, trim(p_reason));
end $$;

-- ---------------------------------------------------------------- reads the server used to do
create or replace function public.app_market_inputs(p_lat double precision, p_lng double precision)
returns jsonb language sql stable security definer set search_path = public as $$
  select public.srv_market_inputs(p_lat, p_lng);
$$;

create or replace function public.app_photo_paths(p_listing uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select public.srv_photo_paths(public._me(), p_listing);
$$;

create or replace function public.app_transport_point(p_listing uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select public.srv_transport_point(public._me(), p_listing);
$$;

-- ---------------------------------------------------------------- administrator (UC-13, UC-14; FR-29, FR-30, SEC-11)
create or replace function public._admin_me()
returns uuid language plpgsql stable security definer set search_path = public as $$
declare v uuid := public._me();
begin
  if not exists (select 1 from public.profiles where id = v and role = 'admin') then perform public._fail('NOT_ADMIN'); end if;
  return v;
end $$;

create or replace function public.app_review_submission(p_submission uuid, p_approve boolean, p_note text)
returns text language plpgsql security definer set search_path = public as $$
begin
  if not p_approve and length(trim(coalesce(p_note, ''))) < 3 then perform public._fail('BAD_INPUT'); end if;
  return public.review_submission(public._admin_me(), p_submission, p_approve, nullif(trim(p_note), ''));
end $$;

create or replace function public.app_suspend_account(p_user uuid, p_days integer, p_reason text)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare v_until timestamptz := now() + make_interval(days => p_days);
begin
  if p_days is null or p_days not between 1 and 3650 or length(trim(coalesce(p_reason, ''))) < 3 then
    perform public._fail('BAD_INPUT');
  end if;
  perform public.suspend_account(public._admin_me(), p_user, v_until, trim(p_reason));
  return v_until;
end $$;

create or replace function public.app_lift_suspension(p_user uuid, p_reason text)
returns void language sql security definer set search_path = public as $$
  select public.suspend_account(public._admin_me(), p_user, null, nullif(trim(p_reason), ''));
$$;

create or replace function public.app_add_market_rate(p_market text, p_low integer, p_high integer, p_date date, p_note text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_admin uuid := public._admin_me(); v_market uuid;
begin
  select id into v_market from public.markets where name = coalesce(p_market, 'Okara');
  if v_market is null then perform public._fail('BAD_INPUT'); end if;
  if p_date is null or p_date > current_date then perform public._fail('BAD_RATE'); end if;
  return public.add_market_rate(v_admin, v_market, p_low, p_high, p_date, nullif(trim(p_note), ''));
end $$;

-- the rules an administrator may change, with their allowed ranges (NFR-10)
create or replace function public.app_set_setting(p_key text, p_value numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_admin uuid := public._admin_me(); v_lo numeric; v_hi numeric; v jsonb;
begin
  select lo, hi into v_lo, v_hi from (values
    ('fulfilment_window_hours', 1, 720), ('penalty_days', 0, 365), ('photos_required', 1, 6),
    ('min_bid_increment', 1, 5000), ('max_bid', 1000, 1000000), ('rating_penalty', 0, 5),
    ('rating_reward', 0, 1), ('rate_stale_days', 0, 30), ('retention_days', 30, 3650)
  ) as t(k, lo, hi) where k = p_key;
  if v_lo is null then perform public._fail('BAD_INPUT'); end if;
  if p_value is null or p_value < v_lo or p_value > v_hi then perform public._fail('BAD_INPUT'); end if;
  v := case when p_value = trunc(p_value) then to_jsonb(p_value::bigint) else to_jsonb(p_value) end;
  perform public.srv_set_setting(v_admin, p_key, v);
  return jsonb_build_object('key', p_key, 'value', v);
end $$;

-- ---------------------------------------------------------------- storage: grain photos (SEC-07, PR-03)
-- who may see a listing's photos: its farmer; agents while it is Active; the agent of its deal; administrators
-- (other farmers never do)
create or replace function public.can_view_listing_photos(p_listing text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare v_id uuid; v_me uuid := auth.uid();
begin
  begin v_id := p_listing::uuid; exception when others then return false; end;
  return exists (select 1 from public.listings l where l.id = v_id and (
            l.farmer_id = v_me or (l.status = 'active' and public.my_role() = 'agent') or public.is_admin()
            or exists (select 1 from public.deals d where d.listing_id = l.id and d.agent_id = v_me
                       and d.status in ('in_fulfilment', 'completed'))));
end $$;

-- the farmer uploads the photos of his own draft listing that has no grade yet: <farmer>/<listing>/<file>.jpg
create or replace function public.can_upload_listing_photo(p_farmer text, p_listing text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare v_id uuid;
begin
  if p_farmer is distinct from auth.uid()::text then return false; end if;
  begin v_id := p_listing::uuid; exception when others then return false; end;
  return exists (select 1 from public.listings l where l.id = v_id and l.farmer_id = auth.uid() and l.status = 'draft')
     and not exists (select 1 from public.grade_results g where g.listing_id = v_id);
end $$;

drop policy if exists "grain photos: farmer uploads own draft" on storage.objects;
create policy "grain photos: farmer uploads own draft" on storage.objects for insert to authenticated
  with check (bucket_id = 'grain-photos'
              and public.can_upload_listing_photo((storage.foldername(name))[1], (storage.foldername(name))[2]));
drop policy if exists "grain photos: listing viewers read" on storage.objects;
create policy "grain photos: listing viewers read" on storage.objects for select to authenticated
  using (bucket_id = 'grain-photos' and public.can_view_listing_photos((storage.foldername(name))[2]));

-- ---------------------------------------------------------------- who may call what
do $$
declare f text;
begin
  foreach f in array array[
    'app_save_grade(uuid, text, text, numeric, jsonb, jsonb, jsonb, jsonb)',
    'app_save_price_estimate(uuid, uuid, uuid, integer, integer, jsonb, boolean, text, jsonb)',
    'app_publish_listing(uuid)', 'app_withdraw_listing(uuid)', 'app_accept_bid(uuid, uuid)',
    'app_place_bid(uuid, integer)', 'app_confirm_deal(uuid)', 'app_report_non_fulfilment(uuid, text)',
    'app_market_inputs(double precision, double precision)', 'app_photo_paths(uuid)', 'app_transport_point(uuid)',
    'app_review_submission(uuid, boolean, text)', 'app_suspend_account(uuid, integer, text)',
    'app_lift_suspension(uuid, text)', 'app_add_market_rate(text, integer, integer, date, text)',
    'app_set_setting(text, numeric)', 'can_view_listing_photos(text)', 'can_upload_listing_photo(text, text)']
  loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
  foreach f in array array['_me()', '_admin_me()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end $$;

-- When the grading server is added (phase 2), the server writes grades again:
--   revoke execute on function public.app_save_grade(uuid, text, text, numeric, jsonb, jsonb, jsonb, jsonb) from authenticated;

-- ===================== migrations/0009_ui_v3.sql =====================
-- =====================================================================
-- DigiArht 0009: what the new screens (Stitch design, app v3) need.
-- Run after 0008. Safe to run twice.
--   * email sign-in: the profile keeps the sign-in email, and an email user gives a contact number, so the
--     other side of a deal can still call (FR-23)
--   * notification settings per user (screen 27), read by the push function
--   * identity check: CNIC number with the photos (screens 06-08, FR-17)
--   * price history and other markets' prices for the insights screen (screen 40, DIR-04)
--   * the oldest app version still allowed (screen 48) and support contacts (screen 43)
-- Nothing here changes a rule of the design document.
-- =====================================================================

-- ------------------------------------------------------------ profiles
alter table public.profiles add column if not exists email text;
alter table public.profiles add column if not exists contact_phone text;
alter table public.profiles add column if not exists notification_prefs jsonb not null default '{}'::jsonb;

do $$ begin
  alter table public.profiles add constraint profiles_contact_phone_check
    check (contact_phone is null or contact_phone ~ '^\+923[0-9]{9}$');
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.profiles add constraint profiles_notification_prefs_check
    check (jsonb_typeof(notification_prefs) = 'object');
exception when duplicate_object then null; end $$;

grant insert (contact_phone) on public.profiles to authenticated;
grant update (contact_phone, notification_prefs) on public.profiles to authenticated;

-- the sign-in phone AND email are copied from the verified sign-in; the app never sets them (FR-01)
create or replace function public.tg_profiles_before_insert()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.role = 'admin' and coalesce(auth.role(), '') <> 'service_role'
     and current_user not in ('postgres', 'supabase_admin') then
    perform public._fail('ROLE_NOT_ALLOWED');
  end if;
  select u.phone, u.email into new.phone, new.email from auth.users u where u.id = new.id;
  if coalesce(new.phone, '') = '' and new.contact_phone is null then
    perform public._fail('CONTACT_PHONE_REQUIRED');        -- an email user must give a number (FR-23)
  end if;
  new.verified := false; new.rating := 5.00; new.suspended_until := null;
  new.completed_deals := 0; new.failed_deals := 0;
  return new;
end $$;

-- FR-23: contact details after a deal; an email user's contact number stands in for the sign-in phone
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
    'farmer', jsonb_build_object('name', f.full_name, 'phone', coalesce(nullif(f.phone, ''), f.contact_phone),
                                 'district', f.district,
                                 'lat', extensions.st_y(l.location::extensions.geometry),
                                 'lng', extensions.st_x(l.location::extensions.geometry),
                                 'location_label', l.location_label),
    'agent',  jsonb_build_object('name', a.full_name, 'phone', coalesce(nullif(a.phone, ''), a.contact_phone),
                                 'business_name', a.business_name, 'market_name', a.market_name,
                                 'rating', a.rating),
    'transport_terms', l.transport_terms);
end $$;
grant execute on function public.deal_contacts(uuid) to authenticated;

-- ------------------------------------------------------------ identity check (FR-17)
alter table public.verification_submissions add column if not exists cnic_number text;
do $$ begin
  alter table public.verification_submissions add constraint verification_cnic_check
    check (cnic_number is null or cnic_number ~ '^[0-9]{5}-[0-9]{7}-[0-9]$');
exception when duplicate_object then null; end $$;

create or replace function public.submit_verification_kyc(p_business_name text, p_market_name text,
                                                          p_cnic text, p_paths text[])
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if p_cnic is null or p_cnic !~ '^[0-9]{5}-[0-9]{7}-[0-9]$' then perform public._fail('BAD_CNIC'); end if;
  if coalesce(trim(p_business_name), '') = '' or coalesce(trim(p_market_name), '') = '' then
    perform public._fail('BAD_INPUT');
  end if;
  v_id := public.submit_verification(p_business_name, p_market_name, p_paths);   -- all the existing checks
  update public.verification_submissions set cnic_number = p_cnic where id = v_id;
  return v_id;
end $$;
revoke all on function public.submit_verification_kyc(text, text, text, text[]) from public, anon;
grant execute on function public.submit_verification_kyc(text, text, text, text[]) to authenticated, service_role;

-- ------------------------------------------------------------ market data for the insights screen
-- monthly AMIS history of one market (default: the farmer's nearest, else Okara)
create or replace function public.market_price_history(p_market text default null, p_months integer default 12)
returns table (market text, price_date date, price numeric)
language sql stable security invoker set search_path = public as $$
  with m as (select id, name from public.markets where name = coalesce(p_market, 'Okara')),
       last as (select max(p.price_date) d from public.market_prices p join m on m.id = p.market_id)
  select m.name, p.price_date, p.price_per_40kg
  from public.market_prices p join m on m.id = p.market_id, last
  where p.price_date > last.d - make_interval(months => greatest(1, least(coalesce(p_months, 12), 120)))
  order by p.price_date;
$$;

-- latest stored price of every market with the one before it, for the comparison list
create or replace function public.market_price_board()
returns table (market text, district text, price_date date, price numeric, previous numeric, rate_low integer,
               rate_high integer, rate_date date)
language sql stable security invoker set search_path = public as $$
  select m.name, m.district, p.price_date, p.price_per_40kg,
         (select p2.price_per_40kg from public.market_prices p2
           where p2.market_id = m.id and p2.price_date < p.price_date order by p2.price_date desc limit 1),
         r.rate_low, r.rate_high, r.rate_date
  from public.markets m
  join lateral (select * from public.market_prices p where p.market_id = m.id
                order by p.price_date desc limit 1) p on true
  left join lateral (select * from public.market_rates r where r.market_id = m.id
                     order by r.rate_date desc, r.created_at desc limit 1) r on true
  order by (r.rate_date is null), p.price_per_40kg desc;
$$;
grant execute on function public.market_price_history(text, integer) to authenticated;
grant execute on function public.market_price_board() to authenticated;

-- ------------------------------------------------------------ settings the new screens read
insert into public.app_settings (key, value, description) values
  ('min_app_version', '"1.0.0"', 'Screen 48: an older app must update before it can be used'),
  ('apk_url',         '""',      'Screen 48: where the newest APK can be downloaded (for example a GitHub release)'),
  ('support_phone',   '""',      'Screen 43: help line shown in the app, +923xxxxxxxxx'),
  ('support_email',   '""',      'Screen 43: help email shown in the app')
on conflict (key) do nothing;

-- administrators change the text settings here (the console has a box for each)
create or replace function public.app_set_text_setting(p_key text, p_value text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_admin uuid := public._admin_me(); v text := trim(coalesce(p_value, ''));
begin
  if p_key not in ('min_app_version', 'apk_url', 'support_phone', 'support_email') then
    perform public._fail('BAD_INPUT');
  end if;
  if p_key = 'min_app_version' and v !~ '^[0-9]+\.[0-9]+\.[0-9]+$' then perform public._fail('BAD_INPUT'); end if;
  if p_key = 'apk_url' and v <> '' and v !~ '^https://' then perform public._fail('BAD_INPUT'); end if;
  if p_key = 'support_phone' and v <> '' and v !~ '^\+923[0-9]{9}$' then perform public._fail('BAD_INPUT'); end if;
  if char_length(v) > 300 then perform public._fail('BAD_INPUT'); end if;
  perform public.srv_set_setting(v_admin, p_key, to_jsonb(v));
  return jsonb_build_object('key', p_key, 'value', v);
end $$;
revoke all on function public.app_set_text_setting(text, text) from public, anon;
grant execute on function public.app_set_text_setting(text, text) to authenticated, service_role;

-- ===================== migrations/0010_test_device_switch.sql =====================
-- =====================================================================
-- DigiArht 0010: a switch for testing several accounts on ONE phone.
-- FR-04 (one account per phone) stays ON by default. For a demo with a single phone, an administrator sets
-- one_account_per_phone = 0 (admin console -> Settings, or the SQL at the end); new profiles then do not bind
-- the phone. Set it back to 1 before real use. Safe to run twice.
-- =====================================================================
insert into public.app_settings (key, value, description) values
  ('one_account_per_phone', '1', 'FR-04: 1 = a phone can hold one account; 0 = testing only, several accounts per phone')
on conflict (key) do nothing;

create or replace function public.tg_profiles_before_insert()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.role = 'admin' and coalesce(auth.role(), '') <> 'service_role'
     and current_user not in ('postgres', 'supabase_admin') then
    perform public._fail('ROLE_NOT_ALLOWED');
  end if;
  select u.phone, u.email into new.phone, new.email from auth.users u where u.id = new.id;
  if coalesce(new.phone, '') = '' and new.contact_phone is null then
    perform public._fail('CONTACT_PHONE_REQUIRED');
  end if;
  if public.setting_num('one_account_per_phone', 1) = 0 then
    new.device_id := null;                                  -- testing: the phone is not bound
  elsif new.device_id is not null
        and exists (select 1 from public.profiles p where p.device_id = new.device_id) then
    perform public._fail('DEVICE_ALREADY_USED');            -- FR-04, with a clear message
  end if;
  new.verified := false; new.rating := 5.00; new.suspended_until := null;
  new.completed_deals := 0; new.failed_deals := 0;
  return new;
end $$;

-- the console may change the new switch (0 or 1); everything else as in 0008
create or replace function public.app_set_setting(p_key text, p_value numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_admin uuid := public._admin_me(); v_lo numeric; v_hi numeric; v jsonb;
begin
  select lo, hi into v_lo, v_hi from (values
    ('fulfilment_window_hours', 1, 720), ('penalty_days', 0, 365), ('photos_required', 1, 6),
    ('min_bid_increment', 1, 5000), ('max_bid', 1000, 1000000), ('rating_penalty', 0, 5),
    ('rating_reward', 0, 1), ('rate_stale_days', 0, 30), ('retention_days', 30, 3650),
    ('one_account_per_phone', 0, 1)
  ) as t(k, lo, hi) where k = p_key;
  if v_lo is null then perform public._fail('BAD_INPUT'); end if;
  if p_value is null or p_value < v_lo or p_value > v_hi then perform public._fail('BAD_INPUT'); end if;
  v := case when p_value = trunc(p_value) then to_jsonb(p_value::bigint) else to_jsonb(p_value) end;
  perform public.srv_set_setting(v_admin, p_key, v);
  return jsonb_build_object('key', p_key, 'value', v);
end $$;

-- For your one-phone demo, run this line too (and set it back to 1 later):
-- update public.app_settings set value = '0' where key = 'one_account_per_phone';

-- ===================== migrations/0011_draft_delete_fix.sql =====================
-- =====================================================================
-- DigiArht 0011: deleting an ungraded draft failed with "infinite recursion detected in policy for relation
-- listings": the delete rule looked at grade_results, whose own rule looks back at listings.
-- The check now runs in a small security-definer function, so no rule is applied twice. Safe to run twice.
-- =====================================================================
create or replace function public.listing_is_graded(p_listing uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.grade_results where listing_id = p_listing);
$$;
revoke all on function public.listing_is_graded(uuid) from public, anon;
grant execute on function public.listing_is_graded(uuid) to authenticated, service_role;

drop policy if exists listings_delete on public.listings;
create policy listings_delete on public.listings for delete to authenticated
  using (farmer_id = (select auth.uid()) and status = 'draft' and not public.listing_is_graded(id));
