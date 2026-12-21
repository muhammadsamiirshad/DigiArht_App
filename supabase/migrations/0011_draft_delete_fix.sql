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
