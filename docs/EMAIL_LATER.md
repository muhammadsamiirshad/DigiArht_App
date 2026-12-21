# Email sign-in: now and later

## Now (no email account needed)
Supabase → Authentication → Sign In / Providers → Email: **enabled**, **Confirm email OFF**.
Email sign-up and sign-in work at once; no email is sent. Forgot-password is the only feature that needs real email.

## Later, when you have the email address you want to send from (Brevo, free, 300 emails/day)
1. Sign up at https://www.brevo.com.
2. Brevo → Senders, Domains & Dedicated IPs → **Senders** → add that address and click the link Brevo emails you.
3. Brevo → SMTP & API → **SMTP** → Generate a new SMTP key. Note:
   server `smtp-relay.brevo.com`, port `587`, login (looks like `xxxx@smtp-brevo.com`, not your Gmail), password = the SMTP key.
4. Supabase → Authentication → Emails → **SMTP Settings** → enable custom SMTP:
   sender email = the address from step 2, sender name `DigiArht`, host / port / username / password from step 3 → Save.
5. Supabase → Authentication → Rate Limits: raise "emails per hour" if needed (30 by default with custom SMTP).
6. Supabase → Authentication → Emails → Templates → **Reset password** body:
   `<p>Your DigiArht code: <b>{{ .Token }}</b></p>`
7. Turn **Confirm email** back ON (Sign In / Providers → Email).
8. Test: sign up in the app with a friend's address; the email should arrive within a minute (check spam).

No app change is needed: the app already shows "Check your email", resend, and the reset-by-code screen.
