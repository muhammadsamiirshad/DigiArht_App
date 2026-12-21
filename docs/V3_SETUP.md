# Upgrading your running app to v3 (Stitch design)

You already have Supabase set up and the app running on your phone. These are the only new steps.
Everything here is free.

## 1. Database: run 0009 (2 min)
Supabase → SQL Editor → paste all of `supabase/migrations/0009_ui_v3.sql` → Run. It is safe to run twice.
(A brand-new project instead runs `supabase/all_migrations.sql`, which now includes 0009.)

It adds: email + contact number on profiles, notification settings, CNIC number on the identity check, the price
history functions for the insights screen, and four text settings (`min_app_version`, `apk_url`,
`support_phone`, `support_email`) that the admin console can now edit.

## 2. Email sign-in (Supabase built-in, free)
Supabase → **Authentication → Sign In / Providers → Email**: enabled.

* **For the viva / demo: turn "Confirm email" OFF.** Supabase's built-in mailer only delivers to addresses that are
  members of your Supabase organisation and only about 2 emails an hour; with confirmation off, sign-up needs no
  email at all.
* Want real confirmation emails later? Authentication → Emails → **SMTP Settings** → use Brevo's free SMTP
  (300 emails/day), then turn "Confirm email" back on. The app already handles "check your email".
* Forgot-password sends a **6-digit code**: Authentication → Emails → Templates → **Reset password** → put
  `{{ .Token }}` in the body, e.g. `<p>Your DigiArht code: <b>{{ .Token }}</b></p>`. (Works for team members
  with the built-in mailer; for everyone after SMTP is set.)

Phone sign-in stays exactly as before (test numbers + OTP 123456). An email user is asked for a contact number,
because after a deal the other side must be able to call (FR-23).

## 3. Road distance (OpenRouteService, free key)
https://openrouteservice.org/dev/#/signup → sign up → **Dashboard → Tokens → Create token** (free: 2,000 routes/day).
Put it in `app/config/dev.json` as `ORS_API_KEY`. Without it the freight calculator uses 1.3 × the straight line and
says so on screen.

## 4. Map
OpenStreetMap, no key, no Google billing. The old `MAPS_API_KEY` line in `android/local.properties` is no longer used
(harmless to leave).

## 5. Push notifications (optional, free)
Follow `docs/PUSH_SETUP.md` (Firebase project + the `push` Edge Function + one database webhook).
Skip it and notifications still arrive live inside the app.

## 6. config/dev.json
Compare with `config/dev.example.json`; new keys: `ORS_API_KEY`, `FIREBASE_API_KEY`, `FIREBASE_APP_ID`,
`FIREBASE_SENDER_ID`, `FIREBASE_PROJECT_ID`. Empty values are fine.

## 7. Run
```
cd app
flutter pub get
flutter analyze
flutter test
flutter run --dart-define-from-file=config/dev.json
```
New packages: `flutter_map`, `latlong2`, `connectivity_plus`, `package_info_plus` (and `google_maps_flutter`,
`image_picker` removed). The Inter font is bundled in `assets/fonts`.

## 8. Admin console
`flutter run -d chrome -t lib/main_admin.dart --dart-define-from-file=config/dev.json`
* **Settings** now also edits `support_phone`, `support_email` (help screen), `min_app_version` and `apk_url`
  (update screen). Raise `min_app_version` above the installed version to demo screen 48; set it back to `1.0.0`.
* **Verifications** now shows the CNIC number and the optional selfie.

## 9. A 10-minute demo path for the viva
1. Farmer (phone 923001111111): Create listing → 120 mun, buyer collects → reserve Rs 2,400 → 3 photos →
   certificate (DEMO tag until the model is connected) → Publish.
2. Arthi (923002222222): if not verified yet, Profile → KYC documents → send, then approve it in the admin console (Verifications). Radar → tap the pin → Freight → View and bid → place Rs 2,450.
3. Farmer: the bid appears live → Accept → deal screen with countdown and the arthi's number.
4. Both: Mark as fulfilled → completed; or the farmer reports non-fulfilment → arthi sees the penalty screen.
5. Settings: switch Dark / Light and اردو / English.

## When the model endpoint is ready
Put its address in `MODEL_API_URL` (docs/MODEL_ENDPOINT.md). Nothing else changes; the DEMO tags disappear for new
gradings.
