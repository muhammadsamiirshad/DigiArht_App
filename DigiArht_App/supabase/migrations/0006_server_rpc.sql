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
