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
