-- =====================================================================
-- Take administrator rights away from a number. Run in Supabase → SQL Editor.
-- The account becomes an ordinary farmer account (its log of past admin actions is kept, SEC-11).
-- Also remove the number from Authentication → Phone → Test phone numbers if nobody should sign in with it.
-- Keep at least one administrator.
-- =====================================================================
update public.profiles p
set role = 'farmer'
from auth.users u
where u.id = p.id
  and p.role = 'admin'
  and u.phone = '923003333333';              -- <-- the number to remove

select p.full_name, u.phone, u.email from public.profiles p join auth.users u on u.id = p.id where p.role = 'admin';
