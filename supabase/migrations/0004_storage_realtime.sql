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
