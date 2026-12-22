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
