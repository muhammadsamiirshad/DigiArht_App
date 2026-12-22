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
