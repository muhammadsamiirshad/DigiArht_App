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
