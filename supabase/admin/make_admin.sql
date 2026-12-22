-- =====================================================================
-- Make a phone number (or email) an administrator. Run in Supabase → SQL Editor.
-- 1. Add the number to Authentication → Sign In / Providers → Phone → Test phone numbers (e.g. 923000000000=123456).
-- 2. Sign in ONCE with it in the admin console, so the account exists (it then says "not an administrator").
-- 3. Change the number below and run this. Sign in to the console again.
-- Run it once per admin: you can have as many administrators as you like.
-- =====================================================================
insert into public.profiles (id, role, full_name)
select id, 'admin', 'DigiArht Admin'
from auth.users
where phone = '923000000000'                 -- <-- the admin's number: 92 + 10 digits, no + and no leading 0
-- where email = 'admin@example.com'         -- <-- or, for an email account, use this line instead
on conflict (id) do update set role = 'admin';

-- Check: every administrator
select p.full_name, u.phone, u.email, p.created_at
from public.profiles p join auth.users u on u.id = p.id
where p.role = 'admin';
