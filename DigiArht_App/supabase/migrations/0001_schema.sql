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
