-- =====================================================================
-- DigiArht 0007: phase 1 (core demo) settings.
--
-- Phase 1 shows the core flow: farmer photos -> grade + price -> listing; agents see listings and bid.
-- Agent verification by an administrator (UC-09, UC-13) comes in phase 2, so until then new agent
-- accounts are marked verified when they are created.
--
-- Deal confirmation and reporting also come in phase 2, so the fulfilment window is set to 30 days:
-- an accepted deal does not expire and reopen the listing in the middle of a demo.
--
-- Phase 2: run
--   update public.app_settings set value = '0'  where key = 'auto_verify_agents';
--   update public.app_settings set value = '48' where key = 'fulfilment_window_hours';
-- (accounts made during phase 1 stay verified; set profiles.verified = false for them if needed)
-- =====================================================================

insert into public.app_settings (key, value, description)
values ('auto_verify_agents', '1', 'Phase 1 only: new agent accounts are verified at sign-up (1 = on, 0 = off)')
on conflict (key) do nothing;

update public.app_settings set value = '720' where key = 'fulfilment_window_hours';

create or replace function public.tg_profiles_before_insert()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- administrator accounts are created by the project team only (UC-15)
  if new.role = 'admin' and coalesce(auth.role(), '') <> 'service_role'
     and current_user not in ('postgres', 'supabase_admin') then
    perform public._fail('ROLE_NOT_ALLOWED');
  end if;
  select u.phone into new.phone from auth.users u where u.id = new.id;
  new.verified := new.role = 'agent' and public.setting_num('auto_verify_agents', 0) = 1;
  new.rating := 5.00; new.suspended_until := null;
  new.completed_deals := 0; new.failed_deals := 0;
  return new;
end $$;
