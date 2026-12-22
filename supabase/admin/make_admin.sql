-- =====================================================================
-- Make an account an administrator. Run in Supabase → SQL Editor.
--   1. Add the number to Authentication → Sign In / Providers → Phone → Test phone numbers (e.g. 923000000000=123456).
--   2. Sign in ONCE with it (admin console or app) so the account exists. Do not pick Farmer or Arthi in the app.
--   3. Put the number below (92 + 10 digits, no + and no leading 0) and Run. Then sign in to the console again.
-- Run it once per admin: you can have as many administrators as you like. For an email account, set v_email.
-- =====================================================================
do $$
declare
  v_phone text := '923000000000';   -- <-- the admin's number
  v_email text := null;             -- <-- or an email account instead, e.g. 'admin@example.com'
  v_user  uuid;
begin
  select id into v_user from auth.users
  where (v_email is null and phone = v_phone) or (v_email is not null and lower(email) = lower(v_email));
  if v_user is null then
    raise exception 'No account for % yet. Sign in once with it (step 2), then run this again.', coalesce(v_email, v_phone);
  end if;
  insert into public.profiles (id, role, full_name) values (v_user, 'admin', 'DigiArht Admin')
  on conflict (id) do update set role = 'admin';
  raise notice '% is now an administrator.', coalesce(v_email, v_phone);
end $$;

-- every administrator
select p.full_name, u.phone, u.email, p.created_at
from public.profiles p join auth.users u on u.id = p.id
where p.role = 'admin';
